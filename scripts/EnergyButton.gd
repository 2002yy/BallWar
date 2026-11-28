extends Button
class_name EnergyButton

# 控制仓旁的"+球"按钮。
#
# V03.2 之前这里是"实心阵营色卡片 + 呼吸光晕"，读起来像网页按钮，和机身不是
# 一种材料。现在换成和设置/暂停/退出同一块 GlassButtonSkin：钢框 + 深色玻璃
# + 阵营色染色 + 1px 能量缝。阵营身份仍在（染色 + 左侧能量灯 + 边缘发光），
# 但不再是整块高饱和色块。
#
# 状态仍是六种（引擎态 NORMAL/HOVER/PRESSED，业务态 LOCKED/DAMAGED/FULL），
# 后三种映射到玻璃的 DISABLED，用灰玻璃 + 灰字 + 百叶格栅表达"点不了"。
#
# 纯展示层：只读 chamber 的状态，不写任何玩法数值。

const GlassSkin = preload("res://scripts/ui/GlassButtonSkin.gd")
const ArtStyleScript = preload("res://scripts/render/ArtStyle.gd")

enum VisualState {
	NORMAL,
	HOVER,
	PRESSED,
	LOCKED,
	DAMAGED,
	FULL,
}

const TINT_MIX: float = 0.30
const GREY_ACCENT := Color(0.44, 0.47, 0.52)
const ALERT_ACCENT := Color(0.86, 0.26, 0.22)

var faction_id: int = 0
var _redrawn_state: int = -1
var visual_state: int = VisualState.NORMAL
var display_text: String = "+球"

# 重绘计数：这个按钮带呼吸，是每帧重绘的，量出来写进报告，不靠推断。
var redraw_count: int = 0


func instrumentation() -> Dictionary:
	return {"redraw_count": redraw_count, "state": visual_state, "spent": is_spent()}


func _ready() -> void:
	flat = true
	clip_contents = false
	text = ""
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


func set_button_status(state_name: String, new_text: String = "") -> void:
	if new_text != "":
		display_text = new_text
	text = ""

	match state_name:
		"locked":
			visual_state = VisualState.LOCKED
			disabled = true
		"damaged":
			visual_state = VisualState.DAMAGED
			disabled = true
		"full":
			visual_state = VisualState.FULL
			disabled = true
		_:
			visual_state = VisualState.NORMAL
			disabled = false

	queue_redraw()


func is_spent() -> bool:
	return visual_state == VisualState.LOCKED or visual_state == VisualState.DAMAGED \
		or visual_state == VisualState.FULL


func _process(_delta: float) -> void:
	if not is_spent():
		match get_draw_mode():
			BaseButton.DRAW_PRESSED, BaseButton.DRAW_HOVER_PRESSED:
				visual_state = VisualState.PRESSED
			BaseButton.DRAW_HOVER:
				visual_state = VisualState.HOVER
			_:
				visual_state = VisualState.NORMAL

	# 只在状态真变了才重绘。
	# 旧版这里每帧 queue_redraw 做呼吸光晕，代价是 4 块按钮每帧重建整份绘制
	# 命令表（含 AA 圆弧细分）；实测把 p95 帧时间抬高约 1.2ms，而呼吸在这个
	# 尺寸上几乎看不出来。按钮是"状态指示器"，不是"一直在动的东西"，去掉。
	if visual_state != _redrawn_state:
		_redrawn_state = visual_state
		queue_redraw()


func _skin_state() -> int:
	if is_spent():
		return GlassSkin.State.DISABLED
	match visual_state:
		VisualState.HOVER:
			return GlassSkin.State.HOVER
		VisualState.PRESSED:
			return GlassSkin.State.PRESSED
	return GlassSkin.State.NORMAL


func _accent() -> Color:
	match visual_state:
		VisualState.LOCKED, VisualState.FULL:
			return GREY_ACCENT
		VisualState.DAMAGED:
			return ALERT_ACCENT
	return GameConfig.faction_color(faction_id)


# 能量灯永不变灰到底：锁定时仍以低饱和显示阵营色，玩家还要知道这是谁的控制仓。
func _lamp_color() -> Color:
	var base: Color = GameConfig.faction_color(faction_id)
	if visual_state == VisualState.DAMAGED:
		return ALERT_ACCENT
	if is_spent():
		return GlassSkin.dull(base, 0.42)
	return base


func _draw() -> void:
	var rect: Rect2 = Rect2(Vector2.ZERO, size)
	if rect.size.x < 8.0 or rect.size.y < 8.0:
		return
	redraw_count += 1

	var accent: Color = _accent()
	var state: int = _skin_state()
	var low: bool = ArtStyleScript.low_effect()

	var info: Dictionary = GlassSkin.paint(self, rect, accent, state, {
		"low_effect": low,
		"tint_mix": TINT_MIX,
	})
	var pane: Rect2 = info["pane"]
	var content: Rect2 = info["content"]

	if is_spent():
		_draw_grille(pane, accent)
	_draw_lamp(content)


func _draw_lamp(content: Rect2) -> void:
	var r: float = clampf(content.size.y * 0.30, 5.0, 7.6)
	var center: Vector2 = Vector2(content.position.x + r + 1.0, content.position.y + content.size.y * 0.5)
	var lamp: Color = _lamp_color()
	var spent: bool = is_spent()

	# 灯座（金属沉孔）：先压一层比玻璃更暗的窝，灯才有"嵌进去"的深度。
	draw_circle(center, r + 2.2, Color(0.016, 0.022, 0.030, 0.96))
	draw_arc(center, r + 1.9, 0.0, TAU, 22, Color(0.0, 0.0, 0.0, 0.55), 1.0, true)

	# 灯芯：两圈叠出球面感，中心亮、边缘暗。
	draw_circle(center, r, Color(lamp.r, lamp.g, lamp.b, 0.34 if spent else 0.92))
	draw_circle(center + Vector2(0.0, -r * 0.12), r * 0.72, Color(lamp.r, lamp.g, lamp.b, 0.26 if spent else 0.66))

	# 熄灭态只跳过灯的高光与外圈，文字必须照画——"锁定/已满"就是靠文字说清的。
	if not spent:
		# 高光用弧不用实心圆：2-3px 的实心圆在这个尺寸会被栅格化成方块。
		draw_arc(center, r * 0.62, PI * 1.12, PI * 1.86, 10, Color(1.0, 1.0, 1.0, 0.42), 1.0, true)
		draw_arc(center, r + 2.6, 0.0, TAU, 22, Color(lamp.r, lamp.g, lamp.b, 0.18), 1.0, true)

	var label: String = display_text if display_text != "" else "+球"
	var font: Font = get_theme_font("font")
	var font_size: int = 15 if size.x < 80.0 else 17
	var text_x: float = center.x + r + 5.0
	var text_rect: Rect2 = Rect2(
		Vector2(text_x, content.position.y),
		Vector2(maxf(18.0, content.end.x - text_x), content.size.y))
	GlassSkin.draw_label(self, label, text_rect, font, font_size, GlassSkin.label_color(_skin_state()),
		HORIZONTAL_ALIGNMENT_LEFT, 2)


# 百叶格栅：两条横线压在玻璃上，表达"这扇门合上了"。
# 上一版用 45° 斜纹，小尺寸下会溢出玻璃面板贴到钢框上，改成横向更干净。
func _draw_grille(pane: Rect2, accent: Color) -> void:
	var inset: float = 4.0
	var line: Color = Color(accent.r, accent.g, accent.b, 0.18)
	for i in range(2):
		var y: float = pane.position.y + pane.size.y * (0.34 + 0.22 * float(i))
		draw_line(Vector2(pane.position.x + inset, y), Vector2(pane.end.x - inset, y), line, 1.0, true)
