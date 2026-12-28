extends Node

# One sheet for quiet, selected and primary actions. The button still owns
# focus, layout and input. Transient highlights draw inside its existing rect.
const Art = preload("res://scripts/render/ArtStyle.gd")
const FACES = preload("res://assets/ui/court_keys.png")
const SYMBOLS = preload("res://assets/ui/court_marks.png")
const STRONG = preload("res://assets/ui/fonts/Strong.tres")
enum Mark { START, DEPLOY, LEARN, WATCH, SAVE, RULES, CLASSIC, EXIT, APPLY, BACK, RESET, MAIL, JOINT, LOAD, AIM, RESUME }
enum Kind { QUIET, PRIMARY, ROUTE, LETTER }
const STATES := ["normal", "hover", "pressed", "hover_pressed", "disabled"]
const COOL := Color("#96eced")
const WARM := Color("#fff0c2")
static var reduced_motion := false
var _target: Control
var _ink: Control
var _tint: Color
var _opening := false
var _elapsed := 0.0
var _duration := 0.0


static func enabled() -> bool:
	return OS.get_environment("BALLWAR_COURT_STUDY") == "1" and not OS.has_feature("mobile")


static func motion_enabled() -> bool:
	return not reduced_motion and not Art.low_effect()


static func _face(row: int, kind: int) -> StyleBoxTexture:
	var box := StyleBoxTexture.new()
	box.texture = FACES
	box.region_rect = Rect2(4, 4 + row * 64, 248, 56)
	for side in 4:
		box.set_texture_margin(side, 11)
	box.content_margin_left = 74 if kind == Kind.ROUTE else 5
	box.content_margin_right = 5
	var down := row == 2 or row == 6
	box.content_margin_top = 3 if down else 2
	box.content_margin_bottom = 1 if down else 2
	return box


static func mark(button: Button, index: int, width := 19) -> void:
	for state in STATES:
		var edge := button.get_theme_stylebox(state) as StyleBoxTexture
		if edge != null:
			edge.content_margin_left = (8 if width <= 15 else 12) if index >= 0 else 5
	if index < 0:
		button.icon = null
		return
	var glyph := AtlasTexture.new()
	glyph.atlas = SYMBOLS
	glyph.region = Rect2(index % 4 * 64, floori(index / 4.0) * 64, 64, 64)
	glyph.filter_clip = true
	button.icon = glyph
	button.add_theme_constant_override("icon_max_width", width)
	button.add_theme_constant_override("h_separation", 4 if width <= 15 else 5)
	button.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT


static func dress(button: Button, kind := Kind.QUIET, icon := -1) -> void:
	var primary := kind == Kind.PRIMARY
	var route := kind == Kind.ROUTE
	var rows := [4, 5, 6, 6, 7] if primary else [0, 1, 3 if route else 2, 3 if route else 2, 7]
	for i in STATES.size():
		button.add_theme_stylebox_override(STATES[i], _face(rows[i], kind))
	var focus := StyleBoxFlat.new()
	focus.draw_center = false
	focus.set_corner_radius_all(7)
	focus.set_border_width_all(2)
	focus.border_color = Color("#ffe39d") if primary else COOL
	focus.set_expand_margin_all(1)
	button.add_theme_stylebox_override("focus", focus)
	if primary:
		button.add_theme_font_override("font", STRONG)
	for state in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
		var ink := Color("#192333") if primary else Color("#edf4fc")
		if state == "disabled":
			ink = Color("#9aa9b9")
		elif route and state.contains("pressed"):
			ink = Color("#b4fff2")
		var slot: String = "font_color" if state == "normal" else "font_" + state + "_color"
		button.add_theme_color_override(slot, ink)
		button.add_theme_color_override("icon_" + state + "_color", ink if primary or state == "disabled" else Color("#b2d9ec"))
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if icon >= 0:
		mark(button, icon, 21 if primary else 18)
	_bind(button, WARM if primary else COOL, false)


static func reveal(panel: Control, foreground: Control = null) -> void:
	_bind(panel, COOL, true, foreground)


static func _bind(control: Control, tint: Color, opening: bool, foreground: Control = null) -> void:
	if control.has_node("CommandFeedback"):
		return
	var fx := new()
	fx.name = "CommandFeedback"
	fx._target = control
	fx._ink = foreground if foreground != null else control
	fx._tint = tint
	fx._opening = opening
	control.add_child(fx)
	fx.set_process(false)
	fx._ink.draw.connect(fx._highlight)
	control.visibility_changed.connect(fx._visibility)
	if not opening:
		control.mouse_entered.connect(fx._play.bind(0.18))
		control.focus_entered.connect(fx._play.bind(0.18))
		(control as Button).button_down.connect(fx._play.bind(0.11))


func _visibility() -> void:
	if not _target.is_visible_in_tree():
		_stop()
	elif _opening:
		_play(0.17)


func _play(seconds: float) -> void:
	if not _target.is_visible_in_tree() or not motion_enabled() or (_target is Button and _target.disabled):
		return
	_elapsed = 0.0
	_duration = seconds
	set_process(true)
	_ink.queue_redraw()


func _stop() -> void:
	_duration = 0
	set_process(false)
	if is_instance_valid(_ink):
		_ink.queue_redraw()


func _process(delta: float) -> void:
	_elapsed += delta
	if _elapsed >= _duration or not motion_enabled():
		_stop()
	else:
		_ink.queue_redraw()


func _highlight() -> void:
	if _duration <= 0 or _target.size.x < 28:
		return
	var t := _elapsed / _duration
	var width := _target.size.x - 20
	var opacity := sin(PI * t)
	if _opening:
		# Only the rim opens. Text and hit targets are live on the first frame.
		var extent: float = maxf(0, _target.size.y - 24) * (1 - pow(1 - t, 3))
		var half_span := width * 0.5 * minf(1, 4 * t)
		# The card's inset content draws in front of its glass layer.
		var origin := _target.global_position - _ink.global_position
		var middle := origin + Vector2(_target.size.x / 2, 3)
		_ink.draw_line(middle - Vector2(half_span, 0), middle + Vector2(half_span, 0), Color(_tint, opacity), 2)
		for edge in [4.0, _target.size.x - 4]:
			var start := origin + Vector2(edge, 12)
			_ink.draw_line(start, start + Vector2(0, extent), Color(_tint, opacity * 0.76), 2)
	else:
		var center := Vector2(10 + width * t, 3)
		var r := minf(23, width * minf(t, 1 - t))
		_target.draw_line(center - Vector2(r, 0), center + Vector2(r, 0), Color(_tint, opacity), 2)
		_target.draw_circle(center, 2, Color(_tint, opacity), true, -1, true)
