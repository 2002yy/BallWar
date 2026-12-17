extends RefCounted
class_name NeutralTheme

# V07-1 clean neutral UI tokens shared by the new player command panel,
# settings/formal setup panels and HUD controls. Presentation only.

const BG_PANEL := Color(0.067, 0.078, 0.098, 0.96)
const BG_ELEVATED := Color(0.105, 0.122, 0.150, 0.96)
const BG_HOVER := Color(0.145, 0.170, 0.205, 0.98)
const BG_PRESSED := Color(0.12, 0.30, 0.42, 0.98)
const BG_DISABLED := Color(0.095, 0.105, 0.122, 0.88)
const BORDER := Color(0.24, 0.29, 0.36, 0.90)
const BORDER_ACCENT := Color(0.38, 0.68, 0.90, 0.95)
const TEXT := Color(0.90, 0.93, 0.97, 0.98)
const TEXT_MUTED := Color(0.62, 0.69, 0.78, 0.95)
const TEXT_DISABLED := Color(0.48, 0.53, 0.60, 0.90)
const WARN := Color(1.0, 0.72, 0.36, 0.98)
const DANGER := Color(0.95, 0.46, 0.42, 0.98)
const SUCCESS := Color(0.56, 0.86, 0.68, 0.98)


static func panel_style(accent: bool = false, radius: int = 10, margin: int = 10) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = BG_PANEL
	style.border_color = BORDER_ACCENT if accent else BORDER
	style.set_border_width_all(1)
	style.set_corner_radius_all(radius)
	style.content_margin_left = float(margin)
	style.content_margin_right = float(margin)
	style.content_margin_top = float(margin)
	style.content_margin_bottom = float(margin)
	return style


static func card_style(accent_color: Color = BORDER) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = BG_ELEVATED
	style.border_color = accent_color
	style.set_border_width_all(1)
	style.set_corner_radius_all(8)
	style.content_margin_left = 8.0
	style.content_margin_right = 8.0
	style.content_margin_top = 6.0
	style.content_margin_bottom = 6.0
	return style


static func apply_panel(panel: Control, accent: bool = false, radius: int = 10, margin: int = 10) -> void:
	if panel == null or not is_instance_valid(panel):
		return
	panel.add_theme_stylebox_override("panel", panel_style(accent, radius, margin))


static func apply_button(button: Button, font_size: int = 13, accent: bool = false) -> void:
	if button == null or not is_instance_valid(button):
		return
	button.add_theme_font_size_override("font_size", font_size)
	button.add_theme_color_override("font_color", TEXT)
	button.add_theme_color_override("font_hover_color", Color.WHITE)
	button.add_theme_color_override("font_pressed_color", Color.WHITE)
	button.add_theme_color_override("font_disabled_color", TEXT_DISABLED)
	var normal := StyleBoxFlat.new()
	normal.bg_color = BG_ELEVATED
	normal.border_color = BORDER_ACCENT if accent else BORDER
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(7)
	normal.content_margin_left = 8.0
	normal.content_margin_right = 8.0
	normal.content_margin_top = 4.0
	normal.content_margin_bottom = 4.0
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = BG_HOVER
	hover.border_color = BORDER_ACCENT
	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = BG_PRESSED
	pressed.border_color = BORDER_ACCENT
	var disabled := normal.duplicate() as StyleBoxFlat
	disabled.bg_color = BG_DISABLED
	disabled.border_color = Color(0.20, 0.23, 0.28, 0.80)
	button.add_theme_stylebox_override("normal", normal)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", pressed)
	button.add_theme_stylebox_override("focus", hover)
	button.add_theme_stylebox_override("disabled", disabled)


static func apply_label(label: Label, font_size: int = 13, color: Color = TEXT) -> void:
	if label == null or not is_instance_valid(label):
		return
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
