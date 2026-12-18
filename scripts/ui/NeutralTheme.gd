extends RefCounted
class_name NeutralTheme

# V07-2 clean slate + warm-ivory UI tokens shared by the player command panel,
# settings/formal setup panels and HUD controls. Presentation only. The look
# matches the miniature tabletop battlefield: calm deep slate surfaces, rounded
# corners, quiet borders, soft shadows and one warm sand accent.

const BG_PANEL := Color(0.094, 0.133, 0.176, 0.95)
const BG_ELEVATED := Color(0.137, 0.188, 0.243, 0.96)
const BG_HOVER := Color(0.188, 0.255, 0.322, 0.98)
const BG_PRESSED := Color(0.204, 0.314, 0.408, 0.98)
const BG_DISABLED := Color(0.110, 0.145, 0.182, 0.88)
const BORDER := Color(0.239, 0.310, 0.384, 0.90)
const BORDER_ACCENT := Color(0.827, 0.698, 0.478, 0.95)
const TEXT := Color(0.953, 0.937, 0.906, 0.98)
const TEXT_MUTED := Color(0.678, 0.733, 0.788, 0.95)
const TEXT_DISABLED := Color(0.470, 0.525, 0.580, 0.90)
const WARN := Color(0.945, 0.776, 0.522, 0.98)
const DANGER := Color(0.875, 0.549, 0.510, 0.98)
const SUCCESS := Color(0.529, 0.765, 0.635, 0.98)


static func panel_style(accent: bool = false, radius: int = 12, margin: int = 10) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = BG_PANEL
	style.border_color = BORDER_ACCENT if accent else BORDER
	style.set_border_width_all(1)
	style.set_corner_radius_all(radius)
	style.content_margin_left = float(margin)
	style.content_margin_right = float(margin)
	style.content_margin_top = float(margin)
	style.content_margin_bottom = float(margin)
	style.anti_aliasing = true
	style.shadow_color = Color(0.0, 0.0, 0.0, 0.24)
	style.shadow_size = 6
	style.shadow_offset = Vector2(0.0, 3.0)
	return style


static func card_style(accent_color: Color = BORDER) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = BG_ELEVATED
	style.border_color = accent_color
	style.set_border_width_all(1)
	style.set_corner_radius_all(9)
	style.content_margin_left = 8.0
	style.content_margin_right = 8.0
	style.content_margin_top = 6.0
	style.content_margin_bottom = 6.0
	style.anti_aliasing = true
	return style


static func apply_panel(panel: Control, accent: bool = false, radius: int = 12, margin: int = 10) -> void:
	if panel == null or not is_instance_valid(panel):
		return
	panel.add_theme_stylebox_override("panel", panel_style(accent, radius, margin))


static func apply_button(button: Button, font_size: int = 13, accent: bool = false) -> void:
	if button == null or not is_instance_valid(button):
		return
	button.add_theme_font_size_override("font_size", font_size)
	button.add_theme_color_override("font_color", TEXT)
	button.add_theme_color_override("font_hover_color", Color("#FFF9EE"))
	button.add_theme_color_override("font_pressed_color", Color("#FFF9EE"))
	button.add_theme_color_override("font_disabled_color", TEXT_DISABLED)
	var normal := StyleBoxFlat.new()
	normal.bg_color = BG_ELEVATED
	normal.border_color = BORDER_ACCENT if accent else BORDER
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(9)
	normal.content_margin_left = 9.0
	normal.content_margin_right = 9.0
	normal.content_margin_top = 5.0
	normal.content_margin_bottom = 5.0
	normal.anti_aliasing = true
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = BG_HOVER
	hover.border_color = BORDER_ACCENT
	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = BG_PRESSED
	pressed.border_color = BORDER_ACCENT
	var disabled := normal.duplicate() as StyleBoxFlat
	disabled.bg_color = BG_DISABLED
	disabled.border_color = Color(0.20, 0.25, 0.31, 0.80)
	button.add_theme_stylebox_override("normal", normal)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", pressed)
	button.add_theme_stylebox_override("hover_pressed", pressed)
	button.add_theme_stylebox_override("focus", hover)
	button.add_theme_stylebox_override("disabled", disabled)


static func apply_label(label: Label, font_size: int = 13, color: Color = TEXT) -> void:
	if label == null or not is_instance_valid(label):
		return
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
