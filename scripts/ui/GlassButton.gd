extends Button
class_name GlassButton

# 顶栏右侧的功能按钮（设置 / 暂停 / 退出）的玻璃机械外观。
#
# 为什么不直接用 Button + theme：Button 的 StyleBoxFlat 只能做圆角，做不出 45°
# 切削；而且 hover / pressed 的默认样式盒会盖在自绘内容上，出现一块灰底。
# 这里把五个样式盒全部换成 StyleBoxEmpty，把四种文字色全部设成全透明，
# 让引擎只负责鼠标命中与 pressed 信号，像素全部由 GlassButtonSkin 画。
#
# 文字仍然读 Button.text（GameStateCoordinator 会把"暂停"改成"继续"），
# 只是改由本脚本绘制，所以中文不会因为字体回退而丢字形。
#
# 阵营无关：按钮色不参与判定。无贴图、无 Shader、不读玩法状态。

const GlassSkin = preload("res://scripts/ui/GlassButtonSkin.gd")
const ArtStyleScript = preload("res://scripts/render/ArtStyle.gd")

# 玻璃里染多少底色。功能按钮不承担阵营识别，染色比 +球 按钮更淡。
const TINT_MIX: float = 0.20

var _state: int = GlassSkin.State.NORMAL
var _label: String = ""
var _accent: Color = Color(0.36, 0.62, 0.86)

# 重绘计数：用来证明功能按钮是事件驱动（状态变了才重画），不是每帧重画。
# 和 BoardChassis.instrumentation() 同一套取证办法。
var redraw_count: int = 0


func instrumentation() -> Dictionary:
	return {"redraw_count": redraw_count, "state": _state}


func _ready() -> void:
	# .tscn 里用 self_modulate 声明按钮身份色（钢蓝 / 蓝 / 红）。取出来当染色源，
	# 然后把自己调回白色，否则整块自绘内容会被二次染色。
	if self_modulate != Color.WHITE:
		_accent = self_modulate
		self_modulate = Color.WHITE

	flat = true
	clip_contents = false
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

	for slot in ["normal", "hover", "pressed", "disabled", "focus"]:
		add_theme_stylebox_override(slot, StyleBoxEmpty.new())
	for key in ["font_color", "font_hover_color", "font_pressed_color", "font_disabled_color",
			"font_focus_color", "font_hover_pressed_color", "font_outline_color"]:
		add_theme_color_override(key, Color(0.0, 0.0, 0.0, 0.0))
	add_theme_constant_override("outline_size", 0)

	# 清空 focus 样式盒会连带删掉引擎默认的焦点框，键盘用户就看不出当前停在哪个
	# 按钮上。这里自己画一圈焦点环，并把 focus 状态接进重绘。
	focus_mode = Control.FOCUS_ALL
	if not focus_entered.is_connected(_on_focus_changed):
		focus_entered.connect(_on_focus_changed)
	if not focus_exited.is_connected(_on_focus_changed):
		focus_exited.connect(_on_focus_changed)

	_label = text
	queue_redraw()


func _on_focus_changed() -> void:
	queue_redraw()


# 状态取引擎自己的绘制模式，不另建一套状态机：toggle / 按住 / 禁用三种情形
# 由 BaseButton 判定，我们只负责把它翻译成材质。
func _process(_delta: float) -> void:
	var next: int = GlassSkin.State.NORMAL
	match get_draw_mode():
		BaseButton.DRAW_DISABLED:
			next = GlassSkin.State.DISABLED
		BaseButton.DRAW_PRESSED, BaseButton.DRAW_HOVER_PRESSED:
			next = GlassSkin.State.PRESSED
		BaseButton.DRAW_HOVER:
			next = GlassSkin.State.HOVER

	if next != _state or text != _label:
		_state = next
		_label = text
		queue_redraw()


func set_accent(color: Color) -> void:
	_accent = color
	queue_redraw()


func accent_color() -> Color:
	return _accent


func visual_state() -> int:
	return _state


func _draw() -> void:
	var rect: Rect2 = Rect2(Vector2.ZERO, size)
	if rect.size.x < 8.0 or rect.size.y < 8.0:
		return
	redraw_count += 1

	var info: Dictionary = GlassSkin.paint(self, rect, _accent, _state, {
		"low_effect": ArtStyleScript.low_effect(),
		"tint_mix": TINT_MIX,
	})
	var content: Rect2 = info["content"]

	var font: Font = get_theme_font("font")
	var font_size: int = get_theme_font_size("font_size")
	GlassSkin.draw_label(self, _label, content, font, font_size, GlassSkin.label_color(_state),
		HORIZONTAL_ALIGNMENT_CENTER, 2)

	if has_focus():
		GlassSkin.draw_focus_ring(self, rect.grow(-2.0), _accent)
