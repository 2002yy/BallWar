extends RefCounted
class_name ChamberRenderer

# 控制仓渲染层。V03.3 裁定：A 主体（切角钢框 / 深玻璃 / 低亮度钢制圆头钉 /
# 细能量边线 / 深色闸片 + 发光门缝）+ B 的简化机械计数器。
#
# 材质与 GlassButtonSkin 同源（钢框 BEZEL、深色玻璃 PANE、1px 能量线），
# 所以控制仓和顶栏按钮是同一套工业语言，而不是两套拼在一起。
#
# 三条硬约束（来自裁定，改这个文件前先读）：
#   1 门几何只读快照里的 left_rect / right_rect / x2_width，绝不重算。物理门位
#     就是渲染门位；闸片、门缝、物理分界三者必须同源。
#   2 闸座上的倍率与发射文字锚在固定槽（gate_left_slot / gate_right_slot），
#     不随闸片宽度缩放。极端门宽下文字会与门缝光重叠，这是已知且已裁定的取舍。
#   3 控制球是视觉主体：着色面与高光都不许比球更亮。球的半径/颜色/高光由
#     ControlBall 自己画，本文件不碰。
#
# 纯展示层：不读也不写任何玩法状态。
const GlassSkin = preload("res://scripts/ui/GlassButtonSkin.gd")
const ArtStyle = preload("res://scripts/render/ArtStyle.gd")

const BEZEL_JAM := Color(0.170, 0.142, 0.114)
const BEZEL_BROKEN := Color(0.092, 0.080, 0.080)
const BEZEL_HI := Color(0.50, 0.58, 0.68, 0.55)
const BEZEL_LO := Color(0.034, 0.043, 0.056, 0.92)
const OUTLINE := Color(0.006, 0.009, 0.013, 0.95)

const PANE_MIX := 0.10
const PANE_JAM := Color(0.052, 0.036, 0.028)
const PANE_BROKEN := Color(0.030, 0.024, 0.024)
const PANE_HI := Color(1.0, 1.0, 1.0, 0.16)
const PANE_FROST := Color(1.0, 1.0, 1.0, 0.030)

const PEG_BODY := Color(0.215, 0.235, 0.275)
const PEG_FACE := Color(0.262, 0.288, 0.332)
const PEG_BROKEN := Color(0.128, 0.104, 0.104)
const PEG_HI := Color(1.0, 1.0, 1.0, 0.18)

const SEAT := Color(0.048, 0.055, 0.068)
const SEAT_JAM := Color(0.062, 0.046, 0.036)
const SEAT_BROKEN := Color(0.040, 0.032, 0.032)
const PLATE_L := Color(0.130, 0.148, 0.162)
const PLATE_R := Color(0.158, 0.144, 0.134)
const PLATE_BROKEN := Color(0.098, 0.082, 0.082)

const STRIP_MULT := Color(0.74, 0.92, 0.22)
const STRIP_LAUNCH := Color(1.0, 0.64, 0.16)
const STRIP_RESERVE := Color(0.26, 0.72, 0.64)
const AMBER := Color(1.0, 0.42, 0.16)

const COUNTER_BG := Color(0.024, 0.030, 0.040, 0.98)
const COUNTER_DIGIT := Color(0.90, 0.94, 1.0, 0.96)
const TEXT := Color(0.94, 0.97, 1.0, 0.96)
const TEXT_JAM := Color(1.0, 0.78, 0.42, 0.96)
const TEXT_BROKEN := Color(0.58, 0.50, 0.50, 0.90)

const CUT := 6.0

static var _path_override: String = ""
static var _counter_cache: Dictionary = {}


# 同构建新旧路径对照用：BALLWAR_CHAMBER_RENDERER=legacy 走 V03.2 的旧绘制体。
# 与 ArtStyle 的 BALLWAR_LOW_EFFECT / BALLWAR_ART_STYLE 同一套约定，只给采集
# 与开销对照用，不改任何玩法行为。
static func _legacy_forced() -> bool:
	if _path_override.is_empty():
		_path_override = OS.get_environment("BALLWAR_CHAMBER_RENDERER").strip_edges().to_lower()
	return _path_override == "legacy"


static func draw(canvas_item: CanvasItem, snapshot: Dictionary) -> void:
	if _legacy_forced():
		draw_legacy(canvas_item, snapshot)
		return
	if ArtStyle.miniature_enabled():
		_draw_miniature(canvas_item, snapshot)
		return
	_draw_v033(canvas_item, snapshot)


# V07-2 miniature pinball device: warm painted cabinet (faction-tinted), dark
# glass playing field, light round pegs, and three clear colour-coded gates at
# the bottom. Every gate rect / seam / peg position still comes from the same
# snapshot geometry as the physics, so door positions never disagree.
static func _draw_miniature(c: CanvasItem, s: Dictionary) -> void:
	var size: Vector2 = s.get("chamber_size", Vector2.ZERO)
	if size.x <= 0.0 or size.y <= 0.0:
		return
	var faction: Color = s.get("faction_color", Color.WHITE)
	var state: String = str(s.get("display_state", "normal"))
	var damaged: bool = state == "damaged"
	var jam: bool = state == "jam"
	var locked: bool = state == "locked"
	var blink: float = float(s.get("blink", 0.5))
	var low: bool = bool(s.get("low_effect", false))
	var gate_height: float = float(s.get("gate_height", 0.0))
	var peg_radius: float = float(s.get("peg_radius", 0.0))
	var pegs: Array = s.get("pegs", [])
	var peg_radii: Array = s.get("peg_radii", [])
	var own: bool = bool(s.get("own_highlight", false))

	var court := s.has("court_font")
	var observer: bool = court and s.get("other_seat", false) and not damaged and not jam and not locked
	var casing: Color = ArtStyle.cabinet_color(faction)
	var glass: Color = Color("#1B2632").lerp(faction, 0.08)
	var ink := Color("#16202A")
	if court:
		casing = Color("#465868").lerp(faction, 0.40 if own else 0.21)
		glass = Color("#101e2a").lerp(faction, 0.12)
	if damaged:
		casing = Color("#8D8079")
		glass = Color("#2A2322")
	elif jam:
		casing = casing.lerp(Color("#C89A66"), 0.45)
		glass = Color("#2B241D")
	elif locked:
		casing = casing.lightened(0.06)

	var outer_rect: Rect2 = Rect2(Vector2(0.0, 0.0), size)
	if not low:
		_rrect_fill(c, Rect2(Vector2(2.2, 3.4), size), 16.0, Color(0.0, 0.0, 0.0, 0.26))
	# Own-chamber highlight: warm ivory halo, quiet enough not to compete.
	if own and not low and not court:
		_rrect_stroke(c, outer_rect.grow(1.6), 17.0, Color(0.96, 0.86, 0.66, 0.90), 2.4)
	_rrect_fill(c, outer_rect.grow(-0.5), 15.0, casing)
	var outer_pts: PackedVector2Array = _round_rect_points(outer_rect.grow(-0.5), 15.0)
	_poly_stroke(c, outer_pts, Color("#1A232C"), 1.8)
	if not low:
		# Soft top bevel on the painted cabinet.
		c.draw_line(Vector2(14, 3), Vector2(size.x - 14, 3), Color(1, 1, 1, 0.46), 1.4, true)

	# Dark title capsule: keeps the faction nickname, mode badge and pending
	# counter readable on every faction colour.
	var compact := c is Node2D and (c as Node2D).scale.x <= 0.60
	var header := Rect2(6.0, 4.0, size.x - 12.0, 25.0) if compact else Rect2(7.0, 7.0, size.x - 14.0, 19.0)
	_rrect_fill(c, header, 7.0, Color(0.095, 0.130, 0.165, 0.94))
	_rrect_stroke(c, header, 7.0, Color(0.30, 0.38, 0.46, 0.55), 1.0)
	# faction tab at the left edge of the header
	_rrect_fill(c, Rect2(header.position.x + 2.0, header.position.y + 3.0, 3.0, header.size.y - 6.0), 1.5, faction.lightened(0.12))

	if court and not damaged:
		_rrect_fill(c, header, 5.0, Color("#142331").lerp(faction, 0.24))
		c.draw_line(Vector2(10, 31), Vector2(size.x - 10, 31), faction.lightened(0.28), 3, true)

	# Thin fire-ratio line below the header (same geometry contract as legacy).
	if not damaged:
		_draw_ratio(c, size, faction, float(s.get("pending_ratio", 0.0)), low)

	# Dark glass playing field.
	var gate_frame: Rect2 = s.get("gate_frame", Rect2())
	var glass_top: float = 37.0
	var glass_bottom: float = maxf(glass_top + 12.0, gate_frame.position.y - 4.0)
	var glass_rect := Rect2(9.0, glass_top, size.x - 18.0, glass_bottom - glass_top)
	_rrect_fill(c, glass_rect, 10.0, glass)
	_rrect_stroke(c, glass_rect, 10.0, Color(0.07, 0.10, 0.13, 0.92), 1.4)
	if not low and not damaged:
		c.draw_line(Vector2(glass_rect.position.x + 6.0, glass_rect.position.y + 1.2), Vector2(glass_rect.end.x - 6.0, glass_rect.position.y + 1.2), Color(1.0, 1.0, 1.0, 0.11), 1.0, true)

	# Pegs: light round-head bumpers at the exact collision positions/radii.
	for i in range(pegs.size()):
		var p: Vector2 = pegs[i]
		var pr: float = float(peg_radii[i]) if i < peg_radii.size() else peg_radius
		if observer:
			c.draw_circle(p, pr, Color("#587486"), true, -1, true)
			c.draw_circle(p - Vector2(0.6, 1.0), pr * 0.70, Color("#97b3c4"), true, -1, true)
			continue
		if court and not damaged:
			# Steel caps stay centred on the actual collision circles.
			c.draw_circle(p + Vector2(1, 2), pr + 1.0, Color("#07101a", 0.8), true, -1, true)
			c.draw_circle(p, pr, Color("#668498"), true, -1, true)
			c.draw_circle(p - Vector2(0.6, 1.0), pr * 0.80, Color("#b3c9d3"), true, -1, true)
			if not low:
				c.draw_circle(p - Vector2.ONE * pr * 0.28, pr * 0.37, Color("#eff8fa"), true, -1, true)
			continue
		var peg_body: Color = Color("#6D625C") if damaged else Color("#DCD8CE")
		var peg_face: Color = Color("#4E4642") if damaged else Color("#F1ECE2")
		c.draw_circle(p + Vector2(0.0, 1.0), pr + 0.8, Color(0.0, 0.0, 0.0, 0.40))
		c.draw_circle(p, pr, Color("#18212A"))
		c.draw_circle(p, maxf(1.0, pr - 1.1), peg_body)
		c.draw_circle(p + Vector2(-pr * 0.10, -pr * 0.12), maxf(0.8, pr * 0.52), peg_face)
		if not low and not damaged:
			c.draw_circle(p + Vector2(-pr * 0.26, -pr * 0.30), maxf(0.6, pr * 0.16), Color(1.0, 1.0, 1.0, 0.78))

	# Gate tray and colour-coded gates (geometry read verbatim from snapshot).
	var band_y: float = size.y - gate_height - 6.0
	var band_h: float = gate_height - 4.0
	var cues: Dictionary = s.get("state_cues", {})
	var seam_width: float = float(cues.get("seam_width", 5.0))
	var seam_dashed: bool = bool(cues.get("seam_dashed", false))
	var left_rect: Rect2 = s.get("left_rect", Rect2())
	var right_rect: Rect2 = s.get("right_rect", Rect2())
	var reserve_rect: Rect2 = s.get("reserve_rect", Rect2())
	var left_text: String = str(s.get("left_gate_text", ""))
	var right_text: String = str(s.get("right_gate_text", ""))

	var col_mult := Color("#D7B66F")
	var col_mats := Color("#DCA45F")
	var col_reserve := Color("#63A8A1")
	var col_launch := Color("#db9570") if court else Color("#DE8B5F")
	if left_text == "建材":
		col_mult = col_mats
	elif left_text == "储备":
		col_mult = col_reserve
	if observer:
		col_mult = col_mult.lerp(glass, 0.22)
		col_launch = Color("#98b1bd")
		col_reserve = col_reserve.lerp(glass, 0.22)
	if damaged:
		col_mult = Color("#6E625C")
		col_launch = Color("#6E625C")
		col_reserve = Color("#5E5752")
	elif jam:
		col_mult = Color("#8C7B67")
		col_launch = Color("#8C7B67")
		col_reserve = Color("#7C7062")
	elif locked:
		col_launch = col_launch.lightened(0.10 + 0.08 * blink)

	_rrect_fill(c, gate_frame, 9.0, Color("#121B24"))
	_rrect_stroke(c, gate_frame, 9.0, Color(0.05, 0.07, 0.09, 0.92), 1.4)
	if not low:
		c.draw_line(Vector2(gate_frame.position.x + 5.0, gate_frame.position.y + 1.0), Vector2(gate_frame.end.x - 5.0, gate_frame.position.y + 1.0), Color(1.0, 1.0, 1.0, 0.10), 1.0, true)

	_draw_miniature_plate(c, left_rect, col_mult, true, low)
	_draw_miniature_plate(c, right_rect, col_launch, false, low)
	if reserve_rect.size.x > 0.0 and reserve_rect.size.y > 0.0:
		_draw_miniature_plate(c, reserve_rect, col_reserve, false, low, true)

	_draw_miniature_seam(c, float(s.get("x2_width", 0.0)), band_y, band_h, seam_width, seam_dashed, blink, low)

	if jam:
		for i in range(7):
			var x: float = 11.0 + float(i) * 14.0
			if x > gate_frame.end.x - 14.0:
				break
			c.draw_line(Vector2(x, band_y + band_h - 2.0), Vector2(x + 12.0, band_y + 2.0), Color(0.96, 0.72, 0.44, 0.32), 1.5)

	# Fixed slots use abbreviated labels on compact rails. Dark ink on the
	# painted colour plates for crisp reading.
	var font: Font = s.get("court_font", ThemeDB.fallback_font)
	var gate_text_color := Color("#17212B")
	if damaged:
		gate_text_color = Color("#EDE6DD")
	if court and not compact and right_text == "发射":
		right_text = "炮弹"
	if compact:
		left_text = {"建材": "材", "储备": "储", "短路": "阻"}.get(left_text, left_text)
		right_text = {"发射": "发", "短路": "阻"}.get(right_text, right_text)
	_draw_slot_text(c, font, left_text, s.get("gate_left_slot", Rect2()),
		24 if compact else int(s.get("gate_left_size", 15)), gate_text_color, HORIZONTAL_ALIGNMENT_LEFT)
	_draw_slot_text(c, font, right_text, s.get("gate_right_slot", Rect2()),
		24 if compact else int(s.get("gate_right_size", 21)), gate_text_color, HORIZONTAL_ALIGNMENT_RIGHT)
	var reserve_slot: Rect2 = s.get("reserve_slot", Rect2())
	if reserve_slot.size.x > 0.0:
		_draw_slot_text(c, font, "储" if compact else "储备", reserve_slot, 21 if compact else 14, gate_text_color, HORIZONTAL_ALIGNMENT_CENTER)

	# Pending fire counter: one clean number right-aligned under the header.
	var counter_rect: Rect2 = s.get("counter_rect", Rect2())
	if compact:
		counter_rect = Rect2(52, 4, size.x - 60, 25)
	if counter_rect.size.x > 4.0:
		if not court:
			_rrect_fill(c, counter_rect.grow(1.0), 4.0, Color(0.055, 0.080, 0.105, 0.94))
		var counter_text: String = "----" if bool(cues.get("counter_dashes", false)) else str(s.get("counter_text", "0"))
		_draw_slot_text(c, font, counter_text, counter_rect.grow(-2.0), 22 if compact else 15,
			Color("#D8CDB8") if damaged else ArtStyle.TEXT_INK, HORIZONTAL_ALIGNMENT_RIGHT)

	# Own-chamber direction strip sits in the quiet gap between the header and
	# the top peg row (ends at the peg top) so no physical peg is ever hidden.
	if bool(s.get("badge_visible", false)):
		var badge_pill := Rect2(11.0, 26.5, size.x - 22.0, 10.5)
		_rrect_fill(c, badge_pill, 5.25, Color(0.085, 0.118, 0.150, 0.94))
		_rrect_stroke(c, badge_pill, 5.25, Color(0.42, 0.52, 0.62, 0.55), 0.9)


static func _round_rect_points(r: Rect2, radius: float) -> PackedVector2Array:
	var rad: float = clampf(radius, 0.0, minf(r.size.x, r.size.y) * 0.5)
	var pts := PackedVector2Array()
	if rad <= 0.01:
		return PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)])
	var corners: Array = [
		[Vector2(r.end.x - rad, r.position.y + rad), -PI * 0.5, 0.0],
		[Vector2(r.end.x - rad, r.end.y - rad), 0.0, PI * 0.5],
		[Vector2(r.position.x + rad, r.end.y - rad), PI * 0.5, PI],
		[Vector2(r.position.x + rad, r.position.y + rad), PI, PI * 1.5],
	]
	for corner in corners:
		var center: Vector2 = corner[0]
		var a0: float = float(corner[1])
		var a1: float = float(corner[2])
		for i in range(5):
			var a: float = a0 + (a1 - a0) * float(i) / 4.0
			pts.append(center + Vector2(cos(a), sin(a)) * rad)
	return pts


static func _rrect_fill(c: CanvasItem, r: Rect2, radius: float, color: Color) -> void:
	if r.size.x <= 0.1 or r.size.y <= 0.1:
		return
	c.draw_colored_polygon(_round_rect_points(r, radius), color)


static func _poly_stroke(c: CanvasItem, pts: PackedVector2Array, color: Color, width: float) -> void:
	if pts.size() < 2:
		return
	var closed: PackedVector2Array = pts.duplicate()
	closed.append(pts[0])
	c.draw_polyline(closed, color, width, true)


static func _rrect_stroke(c: CanvasItem, r: Rect2, radius: float, color: Color, width: float) -> void:
	if r.size.x <= 0.1 or r.size.y <= 0.1:
		return
	_poly_stroke(c, _round_rect_points(r, radius), color, width)


static func _draw_miniature_plate(c: CanvasItem, r: Rect2, fill: Color, is_left: bool, low: bool, center_label: bool = false) -> void:
	if r.size.x <= 0.1 or r.size.y <= 0.1:
		return
	_rrect_fill(c, r, 5.0, fill)
	if not low:
		# Top gloss strip clipped to the rounded body.
		var gloss := Rect2(r.position.x + 2.0, r.position.y + 1.2, maxf(0.0, r.size.x - 4.0), maxf(1.0, r.size.y * 0.28))
		c.draw_rect(gloss, Color(1.0, 1.0, 1.0, 0.22), true)
	_rrect_stroke(c, r, 5.0, Color(0.07, 0.10, 0.13, 0.85), 1.2)
	# Inner bright lip on the side facing the seam: the two gates clearly meet.
	var lip_w: float = minf(2.2, r.size.x)
	var lip_x: float = r.position.x if is_left else (r.end.x - lip_w)
	if not center_label:
		c.draw_rect(Rect2(lip_x, r.position.y + 1.0, lip_w, maxf(1.0, r.size.y - 2.0)), Color(1.0, 0.96, 0.86, 0.55), true)


static func _draw_miniature_seam(c: CanvasItem, split: float, band_y: float, band_h: float,
		seam_width: float, dashed: bool, blink: float, low: bool) -> void:
	if split <= 0.0 or seam_width <= 0.0:
		return
	var w: float = seam_width
	var col: Color = Color(1.0, 0.95, 0.84, 0.70 + 0.18 * blink)
	if dashed:
		col = Color(0.94, 0.64, 0.38, 0.72)
	elif w > 6.0:
		col = Color(1.0, 0.98, 0.90, 0.88 + 0.10 * blink)
	if not low:
		c.draw_rect(Rect2(split - w * 1.7, band_y, w * 3.4, band_h), Color(col.r, col.g, col.b, 0.16), true)
	if dashed:
		var gap: float = 3.0
		var seg: float = (band_h - gap * 2.0) / 3.0
		for i in range(3):
			var y0: float = band_y + float(i) * (seg + gap)
			c.draw_rect(Rect2(split - w * 0.5, y0, w, seg), col, true)
		return
	c.draw_rect(Rect2(split - w * 0.5, band_y, w, band_h), col, true)


# ---------------------------------------------------------------------------
# V03.3 呈现
# ---------------------------------------------------------------------------
static func _draw_v033(c: CanvasItem, s: Dictionary) -> void:
	var size: Vector2 = s.get("chamber_size", Vector2.ZERO)
	if size.x <= 0.0 or size.y <= 0.0:
		return
	var faction: Color = s.get("faction_color", Color.WHITE)
	var state: String = str(s.get("display_state", "normal"))
	var damaged: bool = state == "damaged"
	var jam: bool = state == "jam"
	var locked: bool = state == "locked"
	var blink: float = float(s.get("blink", 0.5))
	var low: bool = bool(s.get("low_effect", false))
	var gate_height: float = float(s.get("gate_height", 0.0))
	var peg_radius: float = float(s.get("peg_radius", 0.0))
	var pegs: Array = s.get("pegs", [])
	var peg_radii: Array = s.get("peg_radii", [])

	var bezel: Color = GlassSkin.BEZEL
	var pane: Color = Color(GlassSkin.PANE.r, GlassSkin.PANE.g, GlassSkin.PANE.b).lerp(faction, PANE_MIX)
	var seat: Color = SEAT
	if damaged:
		bezel = BEZEL_BROKEN
		pane = PANE_BROKEN
		seat = SEAT_BROKEN
	elif jam:
		bezel = BEZEL_JAM
		pane = PANE_JAM
		seat = SEAT_JAM

	# 状态的结构级信号只从模型来（ChamberDrawModel.state_cues_for），渲染层
	# 不自己再判一次，否则"断言看的"和"画出来的"会分叉。
	var cues: Dictionary = s.get("state_cues", {})
	var seam_width: float = float(cues.get("seam_width", 5.0))
	var seam_dashed: bool = bool(cues.get("seam_dashed", false))
	var conduit_mode: String = str(cues.get("conduit", "solid"))
	var conduit_pulse: bool = bool(cues.get("conduit_pulse", false))
	var counter_dashes: bool = bool(cues.get("counter_dashes", false))

	var band_y: float = size.y - gate_height - 6.0
	var band_h: float = gate_height - 4.0

	# 1 钢框：切角多边形，上沿亮 / 下沿暗，外圈 1px 近黑轮廓。
	#   落影只在普通特效画：它把舱体从机架上抬起来，但不携带任何信息。
	var outer_pts: PackedVector2Array = GlassSkin.rounded(Rect2(Vector2.ZERO, size), CUT)
	if not low and not damaged:
		c.draw_colored_polygon(GlassSkin.rounded(Rect2(Vector2(0.0, 1.5), size), CUT), Color(0.0, 0.0, 0.0, 0.34))
	c.draw_colored_polygon(outer_pts, bezel)
	c.draw_polyline(GlassSkin._closed(outer_pts), OUTLINE, 1.0, true)
	c.draw_polyline(GlassSkin._top_edge(outer_pts), BEZEL_HI, 1.0, true)
	c.draw_polyline(GlassSkin._bottom_edge(outer_pts), BEZEL_LO, 1.2, true)

	# 2 深色玻璃面：alpha 0.97，几乎不透，球的对比度靠它兜底。
	var pane_rect: Rect2 = Rect2(Vector2(3.5, 3.5), size - Vector2(7.0, 7.0))
	var pane_cut: float = maxf(2.0, CUT - 3.0)
	var pane_pts: PackedVector2Array = GlassSkin.rounded(pane_rect, pane_cut)
	c.draw_colored_polygon(pane_pts, Color(pane.r, pane.g, pane.b, GlassSkin.PANE_ALPHA))
	c.draw_polyline(GlassSkin._top_edge(pane_pts), PANE_HI, 1.0, true)
	c.draw_polyline(GlassSkin._bottom_edge(pane_pts), Color(0.0, 0.0, 0.0, 0.34), 1.0, true)

	# 3 结霜线：唯一纯装饰的元素，低特效整段跳过。
	if not low and not damaged:
		var fx0: float = pane_rect.position.x + pane_cut
		var fx1: float = pane_rect.end.x - pane_cut
		c.draw_line(Vector2(fx0, band_y - 4.0), Vector2(fx1, band_y - 4.0), PANE_FROST, 1.0, true)
		c.draw_line(Vector2(fx0, 40.0), Vector2(fx1, 40.0), PANE_FROST, 1.0, true)

	# 4 铭牌：阵营色只做底纹，不再整圈描边。名字由 Label 节点画（17px）。
	var plate: Rect2 = Rect2(Vector2(9.0, 9.0), Vector2(size.x - 18.0, 22.0))
	c.draw_rect(plate, Color(faction.r, faction.g, faction.b, 0.11), true)
	if not low:
		c.draw_line(plate.position, Vector2(plate.end.x, plate.position.y), Color(1.0, 1.0, 1.0, 0.07), 1.0)
	var plate_line: Color = Color(faction.r, faction.g, faction.b, 0.30)
	if damaged:
		plate_line = Color(0.42, 0.24, 0.24, 0.55)
	elif jam:
		plate_line = Color(AMBER.r, AMBER.g, AMBER.b, 0.50)
	c.draw_line(Vector2(9.0, plate.end.y), Vector2(plate.end.x, plate.end.y), plate_line, 1.0)

	# 5 待发数字：铭牌右侧固定窗口 + 壁内细分隔线，等宽格、右对齐、不补前导零。
	_draw_counter(c, s.get("counter_rect", Rect2()), int(s.get("counter_cells", 4)),
		str(s.get("counter_text", "0")), counter_dashes, low)

	# 6 火力比例线：分母恒定（本局待发上限），发射期间分子是本轮实际剩余。
	if not damaged:
		_draw_ratio(c, size, faction, float(s.get("pending_ratio", 0.0)), low)

	# 7 能量边线：左右内壁两条 1px 导管。短路时断成三段（通路中断），
	#   损坏时熄灭。这是状态的结构级信号，不只靠颜色。
	_draw_conduits(c, size, faction, conduit_mode, conduit_pulse, blink, low, band_y)

	# 8 碰撞钉：低亮度钢制圆头。旧的 faction 光晕整圈删掉——那是钉子抢视线的
	#   主因（每颗钉外面一圈 r+3 的 alpha 填充，21 颗合计 6596px²）。
	#   逐钉半径与碰撞同源：贴墙的 4 排钉只画一半大，否则会探出舱体。
	for i in range(pegs.size()):
		var p: Vector2 = pegs[i]
		var pr: float = float(peg_radii[i]) if i < peg_radii.size() else peg_radius
		var body: Color = PEG_BROKEN if damaged else PEG_BODY
		c.draw_circle(p + Vector2(0.0, 1.0), pr + 0.6, Color(0.0, 0.0, 0.0, 0.42))
		c.draw_circle(p, pr, body)
		c.draw_circle(p + Vector2(0.0, -pr * 0.14), pr * 0.64,
			PEG_BROKEN if damaged else PEG_FACE)
		if not low and not damaged:
			c.draw_circle(p + Vector2(-pr * 0.22, -pr * 0.30), pr * 0.24, PEG_HI)

	# 9 闸座 + 两片闸片 + 门缝。几何全部来自快照（物理同源）。
	var seat_rect: Rect2 = s.get("gate_frame", Rect2())
	c.draw_rect(seat_rect, seat, true)
	c.draw_rect(seat_rect, Color(0.0, 0.0, 0.0, 0.74), false, 1.5)
	if not low:
		c.draw_line(seat_rect.position, Vector2(seat_rect.end.x, seat_rect.position.y), Color(1.0, 1.0, 1.0, 0.08), 1.0)

	var left_rect: Rect2 = s.get("left_rect", Rect2())
	var right_rect: Rect2 = s.get("right_rect", Rect2())
	var strip_l: Color = s.get("left_strip_color", STRIP_MULT)
	var strip_r: Color = STRIP_LAUNCH
	if damaged:
		strip_l = Color(0.26, 0.20, 0.20)
		strip_r = Color(0.26, 0.20, 0.20)
	elif jam:
		strip_l = Color(0.46, 0.38, 0.30)
		strip_r = Color(0.46, 0.38, 0.30)
	elif locked:
		strip_l = strip_l.lerp(Color.WHITE, 0.35)
		strip_r = STRIP_LAUNCH.lerp(Color.WHITE, 0.35)

	_draw_plate(c, left_rect, PLATE_BROKEN if damaged else PLATE_L, strip_l, true, low)
	_draw_plate(c, right_rect, PLATE_BROKEN if damaged else PLATE_R, strip_r, false, low)
	var reserve_rect: Rect2 = s.get("reserve_rect", Rect2())
	if reserve_rect.size.x > 0.0 and reserve_rect.size.y > 0.0:
		_draw_plate(c, reserve_rect, PLATE_BROKEN if damaged else PLATE_R, STRIP_RESERVE, false, low)

	_draw_seam(c, float(s.get("x2_width", 0.0)), band_y, band_h, seam_width, seam_dashed, blink, low)

	# 10 短路斜纹：画在闸座上，宽度按舱内宽裁，不再溢出舱体。
	if jam:
		for i in range(7):
			var x: float = 11.0 + float(i) * 14.0
			if x > seat_rect.end.x - 14.0:
				break
			c.draw_line(Vector2(x, band_y + band_h - 2.0), Vector2(x + 12.0, band_y + 2.0),
				Color(1.0, 0.42, 0.16, 0.26), 1.5)

	# 11 固定的倍率/发射文字。最后画：门缝光从文字下面穿过时，2px 暗描边
	#    让文字仍然可读（极端门宽下的已知取舍）。
	var font: Font = ThemeDB.fallback_font
	var text_color: Color = TEXT
	if damaged:
		text_color = TEXT_BROKEN
	elif jam:
		text_color = TEXT_JAM
	_draw_slot_text(c, font, str(s.get("left_gate_text", "")), s.get("gate_left_slot", Rect2()),
		int(s.get("gate_left_size", 15)), text_color, HORIZONTAL_ALIGNMENT_LEFT)
	_draw_slot_text(c, font, str(s.get("right_gate_text", "")), s.get("gate_right_slot", Rect2()),
		int(s.get("gate_right_size", 21)), text_color, HORIZONTAL_ALIGNMENT_RIGHT)
	var reserve_slot: Rect2 = s.get("reserve_slot", Rect2())
	if reserve_slot.size.x > 0.0:
		_draw_slot_text(c, font, "储备", reserve_slot, 13, text_color, HORIZONTAL_ALIGNMENT_CENTER)


static func _draw_plate(c: CanvasItem, r: Rect2, body: Color, strip: Color, is_left: bool, low: bool) -> void:
	if r.size.x <= 0.0 or r.size.y <= 0.0:
		return
	c.draw_rect(r, body, true)
	if not low:
		c.draw_line(r.position, Vector2(r.end.x, r.position.y), Color(1.0, 1.0, 1.0, 0.10), 1.0)
	c.draw_rect(r, Color(0.0, 0.0, 0.0, 0.62), false, 1.0)
	# 内缘发光条：只有朝门缝那一侧亮，一眼读出"两片闸在这里合拢"。
	var w: float = minf(2.0, r.size.x)
	var gx: float = r.end.x - w if is_left else r.position.x
	c.draw_rect(Rect2(Vector2(gx, r.position.y + 1.0), Vector2(w, maxf(1.0, r.size.y - 2.0))), strip, true)


static func _draw_seam(c: CanvasItem, split: float, band_y: float, band_h: float,
		seam_width: float, dashed: bool, blink: float, low: bool) -> void:
	if split <= 0.0 or seam_width <= 0.0:
		return
	var w: float = seam_width
	var col: Color = Color(1.0, 0.86, 0.52, 0.55 + 0.18 * blink)
	if dashed:
		col = Color(AMBER.r, AMBER.g, AMBER.b, 0.62)
	elif w > 6.0:
		col = Color(1.0, 0.97, 0.88, 0.78 + 0.20 * blink)
	# 外发光：一圈低透明填充，低特效跳过（门缝本体留着，它是物理门位）。
	if not low:
		c.draw_rect(Rect2(Vector2(split - w * 1.8, band_y), Vector2(w * 3.6, band_h)),
			Color(col.r, col.g, col.b, 0.13), true)
	if dashed:
		# 短路：门缝断成三段，与"通路中断"一致。
		var gap: float = 3.0
		var seg: float = (band_h - gap * 2.0) / 3.0
		for i in range(3):
			var y0: float = band_y + float(i) * (seg + gap)
			c.draw_rect(Rect2(Vector2(split - w * 0.5, y0), Vector2(w, seg)),
				Color(col.r, col.g, col.b, col.a * (0.7 if i == 1 else 1.0)), true)
		return
	c.draw_rect(Rect2(Vector2(split - w * 0.5, band_y), Vector2(w, band_h)), col, true)


static func _draw_conduits(c: CanvasItem, size: Vector2, faction: Color, mode: String,
		pulse: bool, blink: float, low: bool, band_y: float) -> void:
	var y0: float = 36.0
	var y1: float = band_y - 4.0
	if y1 <= y0:
		return
	for side in range(2):
		var x: float = 6.0 if side == 0 else size.x - 6.0
		if mode == "off":
			continue  # 损坏：能量线熄灭，比任何颜色都明确
		if mode == "broken":
			# 短路：断流，两处缺口
			var seg: float = (y1 - y0 - 44.0) / 3.0
			for i in range(3):
				var sy: float = y0 + float(i) * (seg + 22.0)
				c.draw_line(Vector2(x, sy), Vector2(x, sy + seg), Color(AMBER.r, AMBER.g, AMBER.b, 0.42), 1.0, true)
			continue
		var a: float = 0.30
		if pulse:
			a = 0.44 + 0.22 * blink
		c.draw_line(Vector2(x, y0), Vector2(x, y1), Color(faction.r, faction.g, faction.b, a), 1.0, true)


static func _draw_ratio(c: CanvasItem, size: Vector2, faction: Color, ratio: float, low: bool) -> void:
	# 轨道整体缩进安全区：右端与数字窗同一条边（W-22），不是 W-9。
	# grid40 时左上炮台的血条从舱体右缘探入约 17px，压在 W-17..W 上；
	# 满火力必须看得见完整的 100% 填充，所以缩的是轨道本身，填充仍按
	# 轨道实际宽度乘比例算——比例不失真，右端也不被压。
	var geo: Dictionary = ratio_geometry(size, ratio)
	var track: Rect2 = geo["track"]
	c.draw_rect(track, Color(1.0, 1.0, 1.0, 0.07), true)
	var w: float = float(geo["fill_width"])
	if w <= 0.0:
		return
	c.draw_rect(Rect2(track.position, Vector2(w, track.size.y)), Color(faction.r, faction.g, faction.b, 0.80), true)
	if not low:
		c.draw_rect(Rect2(track.position, Vector2(w, 1.0)), Color(1.0, 1.0, 1.0, 0.22), true)


# 比例线几何的唯一来源：绘制与断言都读这里，避免"测试看的"和"画出来的"分叉。
# 右端 22px 是安全区约束——它必须与数字窗右端对齐，理由见 _draw_ratio。
static func ratio_geometry(size: Vector2, ratio: float) -> Dictionary:
	var track: Rect2 = Rect2(Vector2(9.0, 33.5), Vector2(size.x - 31.0, 2.0))
	var r: float = clampf(ratio, 0.0, 1.0)
	var fill_w: float = 0.0
	if r > 0.002:
		fill_w = maxf(1.0, track.size.x * r)
	return {"track": track, "fill_width": fill_w, "safe_margin": 22.0}


static func _draw_counter(c: CanvasItem, rect: Rect2, cells: int, text: String, dashes: bool, low: bool) -> void:
	if rect.size.x <= 4.0:
		return
	c.draw_rect(rect, COUNTER_BG, true)
	c.draw_rect(rect, Color(0.0, 0.0, 0.0, 0.66), false, 1.0)
	if not low:
		c.draw_line(rect.position, Vector2(rect.end.x, rect.position.y), Color(1.0, 1.0, 1.0, 0.10), 1.0)

	var safe_cells: int = maxi(1, cells)
	var cell_w: float = rect.size.x / float(safe_cells)
	# 细分隔线：机械计数器的"位"，比四个独立边框省一半线脚，在 0.74 缩放下
	# 也不会挤成四个分离的盒子（裁定点名要简化）。
	for i in range(1, safe_cells):
		var x: float = rect.position.x + float(i) * cell_w
		c.draw_line(Vector2(x, rect.position.y + 2.0), Vector2(x, rect.end.y - 2.0),
			Color(1.0, 1.0, 1.0, 0.10), 1.0)

	if dashes:
		# 损坏：四个短横杠。形状本身在说"这个计数器不工作了"，不只靠颜色。
		for i in range(safe_cells):
			var cx: float = rect.position.x + (float(i) + 0.5) * cell_w
			c.draw_rect(Rect2(Vector2(cx - 2.5, rect.position.y + rect.size.y * 0.5 - 0.75),
				Vector2(5.0, 1.5)), Color(0.62, 0.40, 0.40, 0.75), true)
		return

	var metrics: Dictionary = counter_metrics(ThemeDB.fallback_font, rect, safe_cells, text)
	var digits: String = str(metrics["digits"])
	var first: int = safe_cells - digits.length()
	for i in range(digits.length()):
		var cell: Rect2 = Rect2(Vector2(rect.position.x + float(first + i) * cell_w, rect.position.y),
			Vector2(cell_w, rect.size.y))
		GlassSkin.draw_label(c, digits.substr(i, 1), cell, ThemeDB.fallback_font,
			int(metrics["font_size"]), COUNTER_DIGIT, HORIZONTAL_ALIGNMENT_CENTER, 1)


static func _draw_slot_text(c: CanvasItem, font: Font, text: String, slot: Rect2, size: int,
		color: Color, align: int) -> void:
	if text.is_empty() or slot.size.x <= 2.0:
		return
	# 槽是硬约束，字号已定；万一某个文案超出就逐级缩，缩到底仍超出则不画
	# （宁可没有，也不画一半——和旧实现的契约一致）。
	var actual: int = size
	while actual > 9 and not gate_label_fits(font, text, slot, actual):
		actual -= 1
	if not gate_label_fits(font, text, slot, actual):
		return
	GlassSkin.draw_label(c, text, slot.grow(-1.0), font, actual, color, align, 0 if color.get_luminance() < 0.25 else 2)


# ---------------------------------------------------------------------------
# 纯函数度量：探针直接断言，不需要渲染，也不需要真实视口
# ---------------------------------------------------------------------------
static func _widest_glyph(font: Font, text: String, size: int) -> float:
	var w: float = 0.0
	for i in range(text.length()):
		w = maxf(w, font.get_string_size(text.substr(i, 1), HORIZONTAL_ALIGNMENT_LEFT, -1, size).x)
	return w


static func counter_metrics(font: Font, rect: Rect2, cells: int, text: String) -> Dictionary:
	var safe_cells: int = maxi(1, cells)
	var cell_w: float = rect.size.x / float(safe_cells)
	var digits: String = ""
	for i in range(text.length()):
		var ch: String = text.substr(i, 1)
		if ch >= "0" and ch <= "9":
			digits += ch
	var shown: String = digits
	if shown.length() > safe_cells:
		shown = shown.substr(shown.length() - safe_cells)

	# 逐级试字号要反复量字宽，按 (字体, 格宽, 数字串) 缓存：每舱每帧省掉
	# 二三十次 get_string_size。数字串的组合只有 0..2187 这一小撮。
	var key: String = "%s|%d|%s" % [font.get_font_name(), int(round(cell_w * 10.0)), shown]
	if _counter_cache.has(key):
		return _counter_cache[key]

	var size: int = 15
	while size > 8 and _widest_glyph(font, shown, size) > cell_w - 2.0:
		size -= 1
	var widest: float = _widest_glyph(font, shown, size)
	var out: Dictionary = {
		"cells": safe_cells,
		"cell_width": cell_w,
		"font_size": size,
		"digits": shown,
		"widest": widest,
		"fits": widest <= cell_w - 2.0,
		"truncated": digits.length() > safe_cells,
	}
	if _counter_cache.size() < 64:
		_counter_cache[key] = out
	return out


static func gate_label_fits(font: Font, text: String, slot: Rect2, size: int) -> bool:
	if text.is_empty():
		return false
	return font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= slot.size.x - 2.0


# ---------------------------------------------------------------------------
# V03.2 旧绘制体。原样保留，只给 BALLWAR_CHAMBER_RENDERER=legacy 与同构建
# 开销对照用；产品默认不走这里。
# ---------------------------------------------------------------------------
static func draw_legacy(canvas_item: CanvasItem, snapshot: Dictionary) -> void:
	var chamber_size: Vector2 = snapshot.get("chamber_size", Vector2.ZERO)
	var gate_height: float = float(snapshot.get("gate_height", 0.0))
	var peg_radius: float = float(snapshot.get("peg_radius", 0.0))
	var pegs: Array = snapshot.get("pegs", [])
	var is_damaged: bool = bool(snapshot.get("is_damaged", false))
	var jammed: bool = bool(snapshot.get("jammed", false))
	var blink: float = float(snapshot.get("blink", 0.0))

	var outer_rect: Rect2 = snapshot.get("outer_rect", Rect2())
	var shell_rect: Rect2 = snapshot.get("shell_rect", Rect2())
	var title_rect: Rect2 = snapshot.get("title_rect", Rect2())
	var inner_rect: Rect2 = snapshot.get("inner_rect", Rect2())
	var gate_frame: Rect2 = snapshot.get("gate_frame", Rect2())
	var left_rect: Rect2 = snapshot.get("left_rect", Rect2())
	var right_rect: Rect2 = snapshot.get("right_rect", Rect2())

	var shell_color: Color = snapshot.get("shell_color", Color.WHITE)
	var border_color: Color = snapshot.get("border_color", Color.WHITE)
	var inner_color: Color = snapshot.get("inner_color", Color.WHITE)
	var light_a: Color = snapshot.get("light_a", Color.WHITE)
	var light_b: Color = snapshot.get("light_b", Color.WHITE)
	var left_color: Color = snapshot.get("left_color", Color.WHITE)
	var right_color: Color = snapshot.get("right_color", Color.WHITE)
	var left_gate_text: String = str(snapshot.get("left_gate_text", ""))
	var right_gate_text: String = str(snapshot.get("right_gate_text", ""))
	var left_gate_font_size: int = int(snapshot.get("left_gate_font_size", 16))
	var right_gate_font_size: int = int(snapshot.get("right_gate_font_size", 16))
	var gate_outline_size: int = int(snapshot.get("gate_outline_size", 1))

	canvas_item.draw_rect(outer_rect, Color(0.0, 0.0, 0.0, 0.22), true)
	canvas_item.draw_rect(outer_rect, shell_color, true)
	canvas_item.draw_rect(shell_rect, Color(0.04, 0.05, 0.07, 0.98), true)
	canvas_item.draw_rect(title_rect, Color(border_color.r, border_color.g, border_color.b, 0.14), true)
	canvas_item.draw_rect(inner_rect, inner_color, true)
	canvas_item.draw_rect(outer_rect, border_color, false, 3.0)
	canvas_item.draw_rect(Rect2(Vector2(4.0, 4.0), chamber_size - Vector2(8.0, 8.0)), Color(border_color.r, border_color.g, border_color.b, 0.16), false, 1.5)

	for rivet in [Vector2(11, 11), Vector2(chamber_size.x - 11, 11), Vector2(11, chamber_size.y - 11), Vector2(chamber_size.x - 11, chamber_size.y - 11)]:
		canvas_item.draw_circle(rivet, 3.0, Color(0.22, 0.24, 0.28))
		canvas_item.draw_circle(rivet + Vector2(-0.8, -0.8), 1.0, Color(1.0, 1.0, 1.0, 0.18))

	for idx in range(2):
		var pos_x: float = chamber_size.x - 28.0 + float(idx) * 10.0
		var c: Color = light_a if idx == 0 else light_b
		canvas_item.draw_circle(Vector2(pos_x, 21.0), 4.2, Color(c.r, c.g, c.b, 0.18))
		canvas_item.draw_circle(Vector2(pos_x, 21.0), 2.8, c)

	if not is_damaged:
		for i in range(5):
			var y: float = inner_rect.position.y + 14.0 + float(i) * 18.0
			canvas_item.draw_line(
				Vector2(inner_rect.position.x + 5.0, y),
				Vector2(inner_rect.end.x - 5.0, y),
				Color(1.0, 1.0, 1.0, 0.025),
				1.0
			)

	for peg in pegs:
		var pcolor: Color = Color(0.40, 0.42, 0.48)
		if is_damaged:
			pcolor = Color(0.18, 0.11, 0.11)
		var glow: Color = Color(border_color.r, border_color.g, border_color.b, 0.12 + blink * 0.05)
		if is_damaged:
			glow = Color(1.0, 0.18, 0.18, 0.12 + blink * 0.08)
		canvas_item.draw_circle(peg, peg_radius + 3.0, glow)
		canvas_item.draw_circle(peg, peg_radius, pcolor)
		canvas_item.draw_circle(peg + Vector2(-1.0, -1.0), peg_radius * 0.42, Color(1.0, 1.0, 1.0, 0.56))

	canvas_item.draw_rect(gate_frame, Color(0.08, 0.09, 0.11, 0.98), true)
	canvas_item.draw_rect(gate_frame, Color(0.0, 0.0, 0.0, 0.76), false, 2.0)
	canvas_item.draw_rect(left_rect, left_color, true)
	canvas_item.draw_rect(right_rect, right_color, true)
	var reserve_rect: Rect2 = snapshot.get("reserve_rect", Rect2())
	if reserve_rect.has_area():
		canvas_item.draw_rect(reserve_rect, Color(0.26, 0.72, 0.64, 0.98), true)
		canvas_item.draw_rect(
			Rect2(reserve_rect.position, Vector2(reserve_rect.size.x, maxf(4.0, reserve_rect.size.y * 0.38))),
			Color(1.0, 1.0, 1.0, 0.12), true
		)
		canvas_item.draw_rect(reserve_rect, Color(0.0, 0.0, 0.0, 0.55), false, 1.2)
	canvas_item.draw_rect(Rect2(left_rect.position, Vector2(left_rect.size.x, maxf(4.0, left_rect.size.y * 0.38))), Color(1.0, 1.0, 1.0, 0.12), true)
	canvas_item.draw_rect(Rect2(right_rect.position, Vector2(right_rect.size.x, maxf(4.0, right_rect.size.y * 0.38))), Color(1.0, 1.0, 1.0, 0.12), true)
	canvas_item.draw_rect(left_rect, Color(0.0, 0.0, 0.0, 0.55), false, 1.2)
	canvas_item.draw_rect(right_rect, Color(0.0, 0.0, 0.0, 0.55), false, 1.2)

	var gate_font = ThemeDB.fallback_font
	_draw_gate_text_legacy(canvas_item, gate_font, left_rect, left_gate_text, left_gate_font_size, gate_outline_size)
	_draw_gate_text_legacy(canvas_item, gate_font, right_rect, right_gate_text, right_gate_font_size, gate_outline_size)
	if reserve_rect.has_area():
		_draw_gate_text_legacy(
			canvas_item, gate_font, reserve_rect, str(snapshot.get("reserve_gate_text", "储备")),
			maxi(10, right_gate_font_size - 4), gate_outline_size
		)

	if jammed:
		for i in range(8):
			var start_x: float = 12.0 + float(i) * 18.0
			canvas_item.draw_line(
				Vector2(start_x, chamber_size.y - gate_height - 10.0),
				Vector2(start_x + 18.0, chamber_size.y - 8.0),
				Color(1.0, 0.42, 0.16, 0.28),
				2.0
			)


static func _draw_gate_text_legacy(
	canvas_item: CanvasItem,
	font: Font,
	rect: Rect2,
	text: String,
	font_size: int,
	outline_size: int
) -> void:
	if text.is_empty():
		return

	var pad_x: float = 2.0
	var draw_width: float = maxf(0.0, rect.size.x - pad_x * 2.0)
	if draw_width <= 0.0:
		return

	# Measure text and reduce font size until it fits the available width.
	# Never output clipped/truncated text — either show it whole or hide it.
	var actual_font_size: int = font_size
	var fits: bool = false
	while actual_font_size >= 10:
		var text_width: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, actual_font_size).x 			+ outline_size * 2.0
		if text_width <= draw_width:
			fits = true
			break
		actual_font_size -= 1

	if not fits:
		return

	var baseline: float = round(rect.position.y + rect.size.y * 0.66)
	canvas_item.draw_string_outline(
		font,
		Vector2(round(rect.position.x + pad_x), baseline),
		text,
		HORIZONTAL_ALIGNMENT_CENTER,
		round(draw_width),
		actual_font_size,
		outline_size,
		Color(0.0, 0.0, 0.0, 0.82)
	)
	canvas_item.draw_string(
		font,
		Vector2(round(rect.position.x + pad_x), baseline),
		text,
		HORIZONTAL_ALIGNMENT_CENTER,
		round(draw_width),
		actual_font_size,
		Color(0.06, 0.08, 0.10, 0.95)
	)
