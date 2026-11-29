extends RefCounted
class_name GlassButtonSkin

# 战场按钮的统一"玻璃机械"皮肤。纯 draw_* 绘制：无贴图、无 Shader、无 StyleBox。
#
# 为什么不用 StyleBoxFlat：本项目机器语言靠 45° 直角切削与 1px 机加工高光立住，
# StyleBoxFlat 只能做圆角。主菜单的 MechShell.gd 已经用同一套办法画外壳，
# 这里沿用同一套办法画按钮，材质语言才不会在菜单和战场之间断层。
#
# 材质分工（三层，和 BoardChassis 的 body / face / lip 三档材料同源）：
#   1 钢制外框  BEZEL         —— 亮于玻璃，负责"框住"
#   2 玻璃面板  PANE(accent)  —— 深色，透出阵营色，负责"身份"与"可读性"
#   3 能量缝    accent 1px    —— 唯一的高饱和线，负责"这是活的硬件"
#
# 关于"保留足够深的底色"（V03.2 裁定要求）：
#   玻璃面板 alpha 固定 0.97，且底色 PANE 本身接近黑。机身底板、走线、百叶窗
#   透过来的影响 <3%，文字永远落在深色面上。玻璃感来自顶部高光带 + 切削 +
#   1px 亮边，不来自真的透明 —— 真的透明会让走线穿过文字，这正是裁定禁止的。
#
# 纯展示层：不读也不写任何玩法状态。

enum State {
	NORMAL,
	HOVER,
	PRESSED,
	DISABLED,
}

# --- 钢框 -------------------------------------------------------------------
const BEZEL := Color(0.175, 0.202, 0.242)
const BEZEL_PRESSED := Color(0.112, 0.132, 0.160)
const BEZEL_HI := Color(0.50, 0.58, 0.68, 0.62)
const BEZEL_LO := Color(0.034, 0.043, 0.056, 0.90)
const BEZEL_OUTER := Color(0.006, 0.009, 0.013, 0.95)

# --- 玻璃面板 ---------------------------------------------------------------
const PANE := Color(0.030, 0.040, 0.056)
const PANE_ALPHA := 0.97
const PANE_HI := Color(1.0, 1.0, 1.0, 0.20)
const PANE_FROST := Color(1.0, 1.0, 1.0, 0.045)
const PANE_SHADOW := Color(0.0, 0.0, 0.0, 0.55)
const DROP_SHADOW := Color(0.0, 0.0, 0.0, 0.34)

# --- 文字 -------------------------------------------------------------------
const LABEL := Color(0.93, 0.96, 1.0)
const LABEL_HOVER := Color(1.0, 1.0, 1.0)
const LABEL_PRESSED := Color(0.82, 0.87, 0.94)
const LABEL_DISABLED := Color(0.52, 0.56, 0.62)
const LABEL_OUTLINE := Color(0.0, 0.0, 0.0, 0.85)

const SEAM_ALPHA: Array = [0.72, 0.98, 0.52, 0.14]
const GLOW_ALPHA: Array = [0.20, 0.58, 0.14, 0.0]


# 45° 切削矩形。顺序：上左 → 上右 → 右下 → 左下，顺时针。
# 索引固定，_top_edge / _bottom_edge 依赖这个顺序。
static func chamfer(r: Rect2, cut: float) -> PackedVector2Array:
	var c: float = clampf(cut, 0.0, minf(r.size.x, r.size.y) * 0.5)
	return PackedVector2Array([
		Vector2(r.position.x + c, r.position.y),
		Vector2(r.end.x - c, r.position.y),
		Vector2(r.end.x, r.position.y + c),
		Vector2(r.end.x, r.end.y - c),
		Vector2(r.end.x - c, r.end.y),
		Vector2(r.position.x + c, r.end.y),
		Vector2(r.position.x, r.end.y - c),
		Vector2(r.position.x, r.position.y + c),
	])


static func _top_edge(pts: PackedVector2Array) -> PackedVector2Array:
	return PackedVector2Array([pts[7], pts[0], pts[1], pts[2]])


static func _bottom_edge(pts: PackedVector2Array) -> PackedVector2Array:
	return PackedVector2Array([pts[3], pts[4], pts[5], pts[6]])


static func _closed(pts: PackedVector2Array) -> PackedVector2Array:
	var out: PackedVector2Array = pts.duplicate()
	out.append(pts[0])
	return out


# 灰化：只压饱和，不整体变暗，否则禁用态会掉进背景里。
static func dull(c: Color, keep: float = 0.18) -> Color:
	var l: float = c.get_luminance()
	return Color(l, l, l).lerp(c, keep)


static func pane_color(accent: Color, state: int, tint_mix: float) -> Color:
	var a: Color = accent
	var m: float = tint_mix
	match state:
		State.HOVER:
			m = minf(0.62, tint_mix + 0.16)
		State.PRESSED:
			m = maxf(0.04, tint_mix - 0.06)
		State.DISABLED:
			a = dull(accent)
			m = minf(0.12, tint_mix)
	var c: Color = PANE.lerp(a, m)
	if state == State.DISABLED:
		c = c.darkened(0.22)
	return Color(c.r, c.g, c.b, PANE_ALPHA)


static func label_color(state: int) -> Color:
	match state:
		State.HOVER:
			return LABEL_HOVER
		State.PRESSED:
			return LABEL_PRESSED
		State.DISABLED:
			return LABEL_DISABLED
	return LABEL


# 画一块玻璃机械按钮，返回内容区与按压位移，调用方据此摆图标与文字。
# opts: low_effect(bool) / tint_mix(float) / cut(float) / glow(bool)
static func paint(c: CanvasItem, rect: Rect2, accent: Color, state: int, opts: Dictionary = {}) -> Dictionary:
	var low: bool = bool(opts.get("low_effect", false))
	var mix: float = float(opts.get("tint_mix", 0.22))
	var body: Rect2 = rect.grow(-1.0)
	var cut: float = float(opts.get("cut", minf(6.0, minf(body.size.x, body.size.y) * 0.26)))
	var press: Vector2 = Vector2(0.0, 1.0) if state == State.PRESSED else Vector2.ZERO

	# 1. 落影：机身底板已经很暗，纯靠 1.5px 下移把按钮从底板上抬起来。
	if not low:
		c.draw_colored_polygon(chamfer(Rect2(body.position + Vector2(0.0, 1.5), body.size), cut), DROP_SHADOW)

	# 2. 钢框：填充 + 外围 1px 暗轮廓 + 上沿高光 / 下沿阴影。
	#    暗轮廓是必需的：钢框亮度接近机身立板时，没有它按钮会"融进"底板。
	var body_pts: PackedVector2Array = chamfer(body, cut)
	c.draw_colored_polygon(body_pts, BEZEL_PRESSED if state == State.PRESSED else BEZEL)
	c.draw_polyline(_closed(body_pts), BEZEL_OUTER, 1.0, true)
	c.draw_polyline(_top_edge(body_pts), BEZEL_HI, 1.0, true)
	c.draw_polyline(_bottom_edge(body_pts), BEZEL_LO, 1.0, true)

	# 3. 玻璃面板：深色 + 阵营染色。alpha 见文件头说明，故意接近不透明。
	#    按下时整块玻璃一起下沉 1px，只有内容位移会读成"文字跳了一下"。
	var pane: Rect2 = Rect2(body.position + Vector2(2.5, 2.5) + press, body.size - Vector2(5.0, 5.0))
	var pane_cut: float = maxf(2.0, cut - 2.0)
	var pane_pts: PackedVector2Array = chamfer(pane, pane_cut)
	c.draw_colored_polygon(pane_pts, pane_color(accent, state, mix))

	# 4. 玻璃厚度：上沿 1px 亮边 + 内侧两条极淡的结霜线 + 下沿两层暗边。
	#    结霜用线不用块：块状反射带的底边会留下一条硬台阶，玻璃上不该有台阶。
	c.draw_polyline(_top_edge(pane_pts), PANE_HI, 1.0, true)
	if not low:
		var fx0: float = pane.position.x + pane_cut
		var fx1: float = pane.end.x - pane_cut
		c.draw_line(Vector2(fx0, pane.position.y + 2.5), Vector2(fx1, pane.position.y + 2.5),
			PANE_FROST, 1.0, true)
		c.draw_line(Vector2(fx0, pane.position.y + 4.5), Vector2(fx1, pane.position.y + 4.5),
			Color(1.0, 1.0, 1.0, 0.022), 1.0, true)
		c.draw_line(Vector2(fx0, pane.end.y - 2.5), Vector2(fx1, pane.end.y - 2.5),
			Color(0.0, 0.0, 0.0, 0.22), 1.0, true)
	c.draw_polyline(_bottom_edge(pane_pts), PANE_SHADOW, 1.0, true)

	# 5. 能量缝：玻璃最上沿 1px 高饱和线，是整块按钮唯一的"活体"信号。
	var seam: float = float(SEAM_ALPHA[clampi(state, 0, SEAM_ALPHA.size() - 1)])
	if seam > 0.01:
		var sy: float = pane.position.y + 0.5
		c.draw_line(Vector2(pane.position.x + pane_cut, sy), Vector2(pane.end.x - pane_cut, sy),
			Color(accent.r, accent.g, accent.b, seam), 1.0, true)

	# 6. 外发光：只有悬停才拉满。低特效直接不画，避免叠加。
	var glow: float = float(GLOW_ALPHA[clampi(state, 0, GLOW_ALPHA.size() - 1)])
	if glow > 0.01 and not low and bool(opts.get("glow", true)):
		var outer: Rect2 = Rect2(rect.position + Vector2(0.5, 0.5), rect.size - Vector2(1.0, 1.0))
		var loop: PackedVector2Array = chamfer(outer, cut + 0.5)
		loop.append(loop[0])
		# 发光色往白里提 30%：设置按钮的钢蓝 accent 太暗，纯 accent 做悬停
		# 几乎看不出来。提亮保留色相，但保证三个按钮的悬停一样清楚。
		var g: Color = accent.lerp(Color.WHITE, 0.30)
		c.draw_polyline(loop, Color(g.r, g.g, g.b, glow), 1.5, true)

	var content: Rect2 = Rect2(pane.position + Vector2(2.0, 2.0), pane.size - Vector2(4.0, 4.0))
	return {
		"pane": pane,
		"content": content,
	}



# 键盘焦点环。自绘皮肤会把引擎默认的焦点框一起清掉，所以要自己补一圈：
# 4px 暗环打底 + 2px 亮环压上，浅底和深底都能读出来；轮廓跟着按钮的切削走。
static func draw_focus_ring(c: CanvasItem, rect: Rect2, accent: Color, cut: float = 5.0) -> void:
	var glow: Color = accent.lerp(Color.WHITE, 0.55)
	var loop: PackedVector2Array = chamfer(rect, cut)
	loop.append(loop[0])
	c.draw_polyline(loop, Color(0.0, 0.0, 0.0, 0.72), 4.0, true)
	c.draw_polyline(loop, Color(glow.r, glow.g, glow.b, 0.95), 2.0, true)


# 居左/居中/居右画一段文字，带 1px 黑描边保证在任何透明度的玻璃上都可读。
static func draw_label(c: CanvasItem, text_value: String, rect: Rect2, font: Font,
		font_size: int, color: Color, align: int = HORIZONTAL_ALIGNMENT_CENTER, outline: int = 2) -> void:
	if text_value == "" or font == null or font_size <= 0:
		return
	var w: float = font.get_string_size(text_value, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var x: float = rect.position.x
	if align == HORIZONTAL_ALIGNMENT_CENTER:
		x = rect.position.x + (rect.size.x - w) * 0.5
	elif align == HORIZONTAL_ALIGNMENT_RIGHT:
		x = rect.end.x - w
	var asc: float = font.get_ascent(font_size)
	var desc: float = font.get_descent(font_size)
	var y: float = rect.position.y + (rect.size.y + asc - desc) * 0.5
	if outline > 0:
		c.draw_string_outline(font, Vector2(x, y), text_value, HORIZONTAL_ALIGNMENT_LEFT, -1,
			font_size, outline, LABEL_OUTLINE)
	c.draw_string(font, Vector2(x, y), text_value, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)
