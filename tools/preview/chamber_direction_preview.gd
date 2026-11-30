extends SceneTree

# V03.3 视觉方向预览（一次性，不进入产品代码）
#
# 目的：在**真实尺寸与真实绘制原语**下比较两套控制仓方向。与 line-art 示意图不同，
# 这里用的是 draw_colored_polygon / draw_circle / draw_line / draw_string，和
# ChamberRenderer 同一套手段，所以像素密度、1px 线、45° 切削都是最终效果。
#
# 控制仓内坐标 = 未缩放坐标（W 115 × H 286），节点整体 scale 由布局给（0.74–0.80）。
# 预览按 scale 3 渲染，等价于屏幕上放大 3 倍看线脚。
#
# 用法：CARDS_OUT=<dir> godot --resolution 1800x920 --script res://tools/preview/chamber_direction_preview.gd

const W: float = 115.0
const H: float = 286.0
const GATE_H: float = 36.0
const TOP_Y: float = 44.0
const PEG_R: float = 7.0
const PEG_DX: float = 36.0
const PEG_DY: float = 34.0

const BLUE := Color(0.20, 0.49, 1.0)
const AMBER := Color(1.0, 0.64, 0.16)
const LIME := Color(0.74, 0.92, 0.22)

# 状态
const S_IDLE: int = 0      # 生产
const S_READY: int = 1     # 等待发射（有存量、门开着、球还没落进来）
const S_FIRING: int = 2    # 正在发射（is_locked）
const S_JAM: int = 3       # 短路
const S_BROKEN: int = 4    # 损坏

const LABELS: Array = ["生产（正常）", "等待发射", "正在发射（锁定）", "短路", "损坏"]

var _out_dir: String = ""


class Bay extends Node2D:
	var dir_id: int = 0
	var state: int = 0

	func _draw() -> void:
		if dir_id == 0:
			_paint_glass()
		elif dir_id == 1:
			_paint_recess()
		else:
			_paint_current()

	# ---------- 现状：直接调用产品渲染器 ----------
	func _paint_current() -> void:
		var snap: Dictionary = ChamberDrawModel.build_snapshot({
			"faction_color": BLUE,
			"chamber_size": Vector2(W, H),
			"gate_height": GATE_H,
			"peg_radius": PEG_R,
			"pegs": _peg_positions(),
			"is_damaged": state == S_BROKEN,
			"is_locked": state == S_FIRING,
			"jammed_time_left": 5.0 if state == S_JAM else 0.0,
			"status_anim_t": 1.1,
			"game_elapsed_time": 0.0,
			"gate_multiplier": 3,
			"scale_x": 0.80,
			"gate_ramp_seconds": 300.0,
			"gate_start_release_ratio": 0.72,
			"gate_end_release_ratio": 0.30,
			"gate_min_ratio": 0.28,
		})
		ChamberRenderer.draw(self, snap)

		# 三个 Label 是节点，不在 _draw 里；按 ControlChamber 的原始参数复刻，否则
		# "现状"会少了那个 76px 大数字，对比就作弊了。
		var f: Font = ThemeDB.fallback_font
		draw_string_outline(f, Vector2(0, 4 + 18), "小蓝", HORIZONTAL_ALIGNMENT_CENTER, W, 17, 3, Color(0, 0, 0, 1))
		draw_string(f, Vector2(0, 4 + 18), "小蓝", HORIZONTAL_ALIGNMENT_CENTER, W, 17, Color(0.85, 0.92, 1.0, 1))
		var pending: String = "2048" if state != S_BROKEN else "X"
		draw_string_outline(f, Vector2(0, 116 + 60), pending, HORIZONTAL_ALIGNMENT_CENTER, W, 76, 4, Color(0, 0, 0, 0.60))
		draw_string(f, Vector2(0, 116 + 60), pending, HORIZONTAL_ALIGNMENT_CENTER, W, 76, Color(1, 1, 1, 0.30))
		var sub: String = "待命 · 8球"
		if state == S_BROKEN:
			sub = "仓室损坏"
		elif state == S_JAM:
			sub = "卡阻 5s"
		elif state == S_FIRING:
			sub = "锁定中"
		draw_string_outline(f, Vector2(0, H - GATE_H - 24 + 16), sub, HORIZONTAL_ALIGNMENT_CENTER, W, 17, 3, Color(0, 0, 0, 1))
		draw_string(f, Vector2(0, H - GATE_H - 24 + 16), sub, HORIZONTAL_ALIGNMENT_CENTER, W, 17, Color(1, 1, 1, 0.98))

	func _peg_positions() -> Array:
		var out: Array = []
		for peg in _pegs():
			out.append(peg["p"])
		return out

	# ---------- 共用几何 ----------
	func _chamfer(r: Rect2, cut: float) -> PackedVector2Array:
		return PackedVector2Array([
			r.position + Vector2(cut, 0.0),
			Vector2(r.end.x - cut, r.position.y),
			Vector2(r.end.x, r.position.y + cut),
			Vector2(r.end.x, r.end.y - cut),
			Vector2(r.end.x - cut, r.end.y),
			Vector2(r.position.x + cut, r.end.y),
			Vector2(r.position.x, r.end.y - cut),
			Vector2(r.position.x, r.position.y + cut),
		])

	func _pegs() -> Array:
		var out: Array = []
		var rows: Array = [3, 4, 3, 4, 3, 4]
		for i in range(rows.size()):
			var n: int = rows[i]
			var y: float = TOP_Y + float(i) * PEG_DY
			var x0: float = PEG_R * 0.5 if n == 4 else (W - PEG_DX * 2.0) * 0.5
			for k in range(n):
				var p := Vector2(x0 + float(k) * PEG_DX, y)
				var r: float = PEG_R * (0.5 if (p.x <= PEG_R * 0.75 or p.x >= W - PEG_R * 0.75) else 1.0)
				out.append({"p": p, "r": r})
		return out

	func _balls() -> Array:
		if state == S_BROKEN:
			return []
		var base := [
			Vector2(26, 62), Vector2(62, 94), Vector2(88, 68), Vector2(44, 130),
			Vector2(74, 162), Vector2(30, 196), Vector2(58, 228),
		]
		if state == S_FIRING or state == S_READY:
			base.append(Vector2(74, H - GATE_H - 26.0))
		return base

	func _draw_balls(faction: Color) -> void:
		# 控制球半径 5.4 是物理值，预览按原值画，不加不减。
		for p in _balls():
			draw_circle(p + Vector2(0.0, 1.2), 6.4, Color(0, 0, 0, 0.50))
			draw_circle(p, 5.4, faction)
			draw_circle(p + Vector2(-1.3, -1.5), 2.3, Color(1, 1, 1, 0.55))
			draw_circle(p + Vector2(1.6, 1.8), 1.0, Color(0, 0, 0, 0.30))

	func _gate_split() -> float:
		# 预览固定在中位；真实值由物理释放比给出，不能改。
		return W * 0.5

	func _state_accent() -> Color:
		match state:
			S_JAM:
				return Color(1.0, 0.46, 0.16)
			S_BROKEN:
				return Color(0.86, 0.18, 0.18)
			_:
				return BLUE

	# ---------- 方向 A：钢框玻璃舱 ----------
	func _paint_glass() -> void:
		var bezel := Color(0.175, 0.202, 0.242)
		var bezel_hi := Color(0.50, 0.58, 0.68, 0.62)
		var bezel_lo := Color(0.034, 0.043, 0.056, 0.90)
		var pane := Color(0.030, 0.040, 0.056)
		var accent := _state_accent()
		if state == S_BROKEN:
			pane = Color(0.075, 0.045, 0.045)

		var cut := 9.0
		# 落影
		draw_colored_polygon(_chamfer(Rect2(Vector2(-1, 1), Vector2(W + 2, H + 2)), cut), Color(0, 0, 0, 0.45))
		# 钢框
		draw_colored_polygon(_chamfer(Rect2(Vector2.ZERO, Vector2(W, H)), cut), bezel)
		# 框上沿高光（左→右两段，制造受光方向）
		var o := _chamfer(Rect2(Vector2.ZERO, Vector2(W, H)), cut)
		draw_polyline(PackedVector2Array([o[0], o[1], o[2]]), bezel_hi, 1.0, true)
		# 框下沿暗边
		draw_polyline(PackedVector2Array([o[4], o[5], o[6]]), bezel_lo, 1.2, true)
		# 外轮廓
		var loop := o.duplicate()
		loop.append(o[0])
		draw_polyline(loop, Color(0.006, 0.009, 0.013, 0.95), 1.0, true)

		# 玻璃面
		var pane_rect := Rect2(Vector2(5, 5), Vector2(W - 10, H - 10))
		draw_colored_polygon(_chamfer(pane_rect, cut - 3.0), pane)

		# 玻璃顶部亮带（三条渐淡）
		for i in range(3):
			var y: float = 6.0 + float(i) * 2.0
			draw_line(Vector2(7, y), Vector2(W - 7, y), Color(1, 1, 1, 0.075 - 0.02 * float(i)), 1.0)
		# 结霜线
		draw_line(Vector2(7, H * 0.30), Vector2(W - 7, H * 0.30), Color(1, 1, 1, 0.045), 1.0)
		draw_line(Vector2(7, H * 0.66), Vector2(W - 7, H * 0.66), Color(1, 1, 1, 0.035), 1.0)

		# 1px 能量缝：贴着钢框内侧，唯一的高饱和线
		var seam := _chamfer(Rect2(Vector2(4, 4), Vector2(W - 8, H - 8)), cut - 2.5)
		var seam_loop := seam.duplicate()
		seam_loop.append(seam[0])
		draw_polyline(seam_loop, Color(accent.r, accent.g, accent.b, 0.42), 1.0, true)

		# 顶部铭牌：阵营色只做底纹，不再整圈描边
		var plate := Rect2(Vector2(9, 9), Vector2(W - 18, 22))
		draw_rect(plate, Color(accent.r, accent.g, accent.b, 0.16), true)
		draw_line(Vector2(9, plate.end.y), Vector2(W - 9, plate.end.y), Color(accent.r, accent.g, accent.b, 0.45), 1.0)
		# 两颗指示灯
		for i in range(2):
			var c := Vector2(W - 22 + float(i) * 9.0, 14.0)
			var lit: bool = state != S_BROKEN and (state != S_JAM or i == 0)
			var lc: Color = accent if lit else Color(0.22, 0.24, 0.28)
			draw_circle(c, 3.6, Color(lc.r, lc.g, lc.b, 0.16))
			draw_circle(c, 2.3, lc)

		# 碰撞钉：钢制圆头
		for peg in _pegs():
			var p: Vector2 = peg["p"]
			var r: float = peg["r"]
			draw_circle(p + Vector2(0, 1.2), r + 1.2, Color(0, 0, 0, 0.45))
			draw_circle(p, r, Color(0.215, 0.235, 0.275))
			draw_circle(p + Vector2(0, -r * 0.16), r * 0.66, Color(0.265, 0.290, 0.335))
			draw_circle(p + Vector2(-r * 0.24, -r * 0.34), r * 0.26, Color(1, 1, 1, 0.20))

		_draw_balls(BLUE)

		# 门区：闸座 + 两片闸片（闸片本身不填饱和色，只在内缘发光）
		var gy: float = H - GATE_H - 8.0
		var seat := Rect2(Vector2(8, gy), Vector2(W - 16, GATE_H + 4))
		draw_rect(seat, Color(0.06, 0.07, 0.09), true)
		draw_line(Vector2(seat.position.x, gy), Vector2(seat.end.x, gy), Color(1, 1, 1, 0.10), 1.0)
		draw_rect(seat, Color(0, 0, 0, 0.70), false, 1.0)

		var split: float = _gate_split()
		var ly: float = H - GATE_H - 6.0
		var lh: float = GATE_H - 4.0
		var left := Rect2(Vector2(10, ly), Vector2(maxf(0, split - 12.0), lh))
		var right := Rect2(Vector2(split + 2.0, ly), Vector2(maxf(0, W - split - 12.0), lh))

		var l_glow := LIME
		var r_glow := AMBER
		if state == S_JAM:
			l_glow = Color(0.55, 0.45, 0.35)
			r_glow = Color(0.55, 0.45, 0.35)
		elif state == S_BROKEN:
			l_glow = Color(0.30, 0.16, 0.16)
			r_glow = Color(0.30, 0.16, 0.16)

		_draw_plate(left, Color(0.145, 0.175, 0.165), l_glow)
		_draw_plate(right, Color(0.175, 0.155, 0.135), r_glow)

		# 门缝：物理门位就在这条 4px 缝上，视觉必须给它一道光
		var seam_col: Color = Color(1.0, 0.86, 0.45, 0.55)
		if state == S_FIRING:
			seam_col = Color(1.0, 0.96, 0.82, 0.95)
		elif state == S_JAM:
			seam_col = Color(1.0, 0.42, 0.16, 0.70)
		elif state == S_BROKEN:
			seam_col = Color(0.34, 0.12, 0.12, 0.45)
		draw_rect(Rect2(Vector2(split - 2.0, ly), Vector2(4.0, lh)), seam_col, true)

		var font := ThemeDB.fallback_font
		_draw_gate_label(font, left, _left_text(), l_glow)
		_draw_gate_label(font, right, _right_text(), r_glow)

		# 短路：门区斜纹
		if state == S_JAM:
			for i in range(5):
				var x: float = 12.0 + float(i) * 18.0
				draw_line(Vector2(x, ly + lh), Vector2(x + 16.0, ly), Color(1.0, 0.42, 0.16, 0.30), 1.6)

		# 名牌文字 + 铭牌右侧小计数器 + 铭牌下 2px 待发线（替代原来的 76px 大数字）
		_draw_name(font, Color(1, 1, 1, 0.92))
		_draw_counter_small()
		_draw_pending_line(accent)

	func _draw_plate(r: Rect2, body: Color, glow: Color) -> void:
		draw_rect(r, body, true)
		draw_line(r.position, Vector2(r.end.x, r.position.y), Color(1, 1, 1, 0.12), 1.0)
		draw_rect(r, Color(0, 0, 0, 0.55), false, 1.0)
		# 闸片只在朝门缝的一侧发光：一道线表示"两片闸在这里合拢"
		var is_left: bool = r.position.x < W * 0.5
		var gx: float = r.end.x - 2.0 if is_left else r.position.x
		draw_rect(Rect2(Vector2(gx, r.position.y + 1.0), Vector2(2.0, r.size.y - 2.0)), glow, true)

	func _draw_gate_label(font: Font, r: Rect2, text: String, tint: Color) -> void:
		if text.is_empty() or r.size.x < 14.0:
			return
		var size: int = 13
		while size > 9 and font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > r.size.x - 2.0:
			size -= 1
		var col := Color(0.93, 0.96, 1.0, 0.96).lerp(tint, 0.18)
		draw_string(font, Vector2(r.position.x, r.position.y + r.size.y * 0.68), text,
			HORIZONTAL_ALIGNMENT_CENTER, r.size.x, size, col)

	func _draw_counter_small() -> void:
		var font := ThemeDB.fallback_font
		var box := Rect2(Vector2(W - 52.0, 12.0), Vector2(40.0, 17.0))
		draw_rect(box, Color(0.045, 0.055, 0.070), true)
		draw_rect(box, Color(0, 0, 0, 0.60), false, 1.0)
		draw_line(box.position, Vector2(box.end.x, box.position.y), Color(1, 1, 1, 0.10), 1.0)
		var txt: String = "2048" if state != S_BROKEN else "----"
		var size: int = 14
		while size > 8 and font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > box.size.x - 4.0:
			size -= 1
		draw_string(font, Vector2(box.position.x, box.position.y + 13.0), txt,
			HORIZONTAL_ALIGNMENT_CENTER, box.size.x, size, Color(0.88, 0.92, 1.0, 0.95))

	func _draw_name(font: Font, col: Color) -> void:
		var txt: String = "小蓝"
		draw_string(font, Vector2(12, 26), txt, HORIZONTAL_ALIGNMENT_LEFT, 60, 16, col)

	func _draw_pending_line(accent: Color) -> void:
		# 待发存量：铭牌下沿 2px 比例线。安静，但有长度就说明有货。
		var y: float = 33.0
		var x0: float = 9.0
		var x1: float = W - 9.0
		var ratio: float = 0.62
		if state == S_BROKEN:
			ratio = 0.0
		elif state == S_JAM:
			ratio = 0.62
		draw_line(Vector2(x0, y), Vector2(x1, y), Color(1, 1, 1, 0.08), 2.0)
		var w: float = (x1 - x0) * ratio
		if w > 1.0:
			var col: Color = accent
			if state == S_FIRING:
				col = Color(1.0, 0.92, 0.60)
			draw_line(Vector2(x0, y), Vector2(x0 + w, y), Color(col.r, col.g, col.b, 0.80), 2.0)

	# ---------- 方向 B：嵌入式仪表舱 ----------
	func _paint_recess() -> void:
		var accent := _state_accent()
		var face := Color(0.085, 0.100, 0.130)
		if state == S_BROKEN:
			face = Color(0.095, 0.070, 0.070)

		# 凹陷：外亮边 → 三层递增暗环 → 内斜面
		var outer := Rect2(Vector2.ZERO, Vector2(W, H))
		draw_rect(outer, Color(0.115, 0.130, 0.155), true)
		draw_line(outer.position, Vector2(outer.end.x, outer.position.y), Color(0.40, 0.45, 0.52, 0.92), 2.0)
		draw_line(outer.position, Vector2(outer.position.x, outer.end.y), Color(0.30, 0.34, 0.40, 0.70), 1.2)
		for i in range(4):
			var inset: float = 1.5 + float(i) * 1.6
			draw_rect(Rect2(Vector2(inset, inset), Vector2(W - inset * 2.0, H - inset * 2.0)),
				Color(0, 0, 0, 0.20 + 0.13 * float(i)), false, 1.8)
		# 底部反光：凹陷的另一半证据，没有它只会看起来"描了一圈黑边"
		draw_line(Vector2(9, H - 9), Vector2(W - 9, H - 9), Color(0.30, 0.34, 0.40, 0.55), 1.0)
		draw_rect(Rect2(Vector2(8, 8), Vector2(W - 16, H - 16)), Color(0.045, 0.052, 0.066), true)
		draw_rect(Rect2(Vector2(8, 8), Vector2(W - 16, H - 16)), face, true)

		# 内斜角 45°（四角切削，点序必须顺时针闭合）
		var inner := Rect2(Vector2(8, 8), Vector2(W - 16, H - 16))
		var c: float = 6.0
		draw_colored_polygon(PackedVector2Array([
			inner.position + Vector2(c, 0.0),
			Vector2(inner.end.x - c, inner.position.y),
			Vector2(inner.end.x, inner.position.y + c),
			Vector2(inner.end.x, inner.end.y - c),
			Vector2(inner.end.x - c, inner.end.y),
			Vector2(inner.position.x + c, inner.end.y),
			Vector2(inner.position.x, inner.end.y - c),
			Vector2(inner.position.x, inner.position.y + c),
		]), Color(0, 0, 0, 0.22))

		# 阵营色导管光带（左右内壁），这是舱体唯一的身份色
		var tube_x := 10.0
		for side in [0, 1]:
			var x: float = tube_x if side == 0 else W - tube_x - 2.0
			var a: float = 0.46 if state != S_BROKEN else 0.08
			if state == S_JAM:
				a = 0.18
			draw_rect(Rect2(Vector2(x, 12), Vector2(2.0, H - GATE_H - 26.0)), Color(accent.r, accent.g, accent.b, a), true)
			if state == S_JAM:
				# 断流：两处缺口
				for gy in [0.32, 0.62]:
					draw_rect(Rect2(Vector2(x - 1.0, H * float(gy)), Vector2(4.0, 9.0)), Color(face.r, face.g, face.b, 1.0), true)

		# 顶部铭牌：只留 1px 亮线与文字，不做色块
		var font := ThemeDB.fallback_font
		draw_string(font, Vector2(13, 26), "小蓝", HORIZONTAL_ALIGNMENT_LEFT, 32, 15, Color(1, 1, 1, 0.88))
		draw_line(Vector2(12, 32), Vector2(W - 12, 32), Color(1, 1, 1, 0.10), 1.0)

		# 沉头铆钉
		for peg in _pegs():
			var p: Vector2 = peg["p"]
			var r: float = peg["r"]
			draw_circle(p + Vector2(0, 0.8), r + 1.0, Color(0, 0, 0, 0.45))
			draw_circle(p, r * 0.92, Color(0.215, 0.235, 0.275))
			draw_circle(p, r * 0.62, Color(0.155, 0.170, 0.200))
			draw_circle(p + Vector2(-r * 0.18, -r * 0.20), r * 0.20, Color(1, 1, 1, 0.26))

		_draw_balls(BLUE)

		# 滑轨门：通宽轨道 + 两片钢闸 + 中间光缝
		var ty: float = H - GATE_H - 6.0
		var th: float = GATE_H - 2.0
		draw_rect(Rect2(Vector2(8, ty), Vector2(W - 16, th)), Color(0.045, 0.050, 0.062), true)
		draw_line(Vector2(8, ty), Vector2(W - 8, ty), Color(0, 0, 0, 0.75), 1.4)
		draw_line(Vector2(8, ty + th), Vector2(W - 8, ty + th), Color(1, 1, 1, 0.07), 1.0)

		var split: float = _gate_split()
		var lw: float = maxf(0.0, split - 10.0)
		var rw: float = maxf(0.0, W - split - 10.0)
		var left := Rect2(Vector2(10, ty + 2.0), Vector2(lw, th - 4.0))
		var right := Rect2(Vector2(split, ty + 2.0), Vector2(rw, th - 4.0))

		var idle := state == S_IDLE
		var firing := state == S_FIRING
		for i in range(2):
			var r: Rect2 = left if i == 0 else right
			var body := Color(0.185, 0.200, 0.230)
			if state == S_BROKEN:
				body = Color(0.150, 0.115, 0.115)
			draw_rect(r, body, true)
			draw_line(r.position, Vector2(r.end.x, r.position.y), Color(1, 1, 1, 0.16), 1.0)
			draw_line(Vector2(r.position.x, r.end.y), r.end, Color(0, 0, 0, 0.55), 1.2)
			# 内侧发光条 = 门缝一侧
			var gx: float = r.end.x - 3.0 if i == 0 else r.position.x + 1.0
			var gcol: Color = LIME if i == 0 else AMBER
			if state == S_JAM or state == S_BROKEN:
				gcol = Color(0.42, 0.36, 0.30) if state == S_JAM else Color(0.30, 0.16, 0.16)
			var ga: float = 0.85
			if idle and i == 1:
				ga = 0.55
			if firing and i == 1:
				ga = 1.0
			draw_rect(Rect2(Vector2(gx, r.position.y + 2.0), Vector2(2.0, r.size.y - 4.0)), Color(gcol.r, gcol.g, gcol.b, ga), true)

		# 门缝光：正在发射时白热
		var seam_col := Color(1.0, 0.86, 0.45, 0.55)
		if firing:
			seam_col = Color(1.0, 0.96, 0.80, 0.95)
		elif state == S_JAM:
			seam_col = Color(1.0, 0.42, 0.16, 0.70)
		elif state == S_BROKEN:
			seam_col = Color(0.35, 0.12, 0.12, 0.5)
		draw_rect(Rect2(Vector2(split - 2.5, ty + 1.0), Vector2(5.0, th - 2.0)), seam_col, true)

		_draw_bay_label(font, left, _left_text())
		_draw_bay_label(font, right, _right_text())

		# 短路：门区斜纹
		if state == S_JAM:
			for i in range(5):
				var x: float = 12.0 + float(i) * 18.0
				draw_line(Vector2(x, ty + th - 2.0), Vector2(x + 14.0, ty + 2.0), Color(1.0, 0.42, 0.16, 0.34), 1.6)

		# 待发数字：机械计数器，右下方三格
		_draw_counter_recess()

	func _draw_bay_label(font: Font, r: Rect2, text: String) -> void:
		if text.is_empty() or r.size.x < 14.0:
			return
		var size: int = 12
		while size > 8 and font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > r.size.x - 2.0:
			size -= 1
		draw_string(font, Vector2(r.position.x, r.position.y + r.size.y * 0.70), text,
			HORIZONTAL_ALIGNMENT_CENTER, r.size.x, size, Color(0.90, 0.93, 0.98, 0.95))

	func _draw_counter_recess() -> void:
		var font := ThemeDB.fallback_font
		var txt: String = "2048" if state != S_BROKEN else "----"
		var cw: float = 14.5
		var total: float = cw * 4.0
		var x0: float = W - 11.0 - total
		var y0: float = 7.0
		for i in range(4):
			var cell := Rect2(Vector2(x0 + float(i) * cw, y0), Vector2(cw - 1.0, 21.0))
			draw_rect(cell, Color(0.035, 0.040, 0.050), true)
			draw_rect(cell, Color(1, 1, 1, 0.10), false, 1.0)
			draw_line(cell.position, Vector2(cell.end.x, cell.position.y), Color(1, 1, 1, 0.12), 1.0)
			draw_string(font, Vector2(cell.position.x, cell.position.y + 16.0), txt.substr(i, 1),
				HORIZONTAL_ALIGNMENT_CENTER, cell.size.x, 14, Color(0.90, 0.94, 1.0, 0.96))

	# ---------- 状态文案（语义与现有一致） ----------
	func _left_text() -> String:
		if state == S_JAM:
			return "短路"
		if state == S_BROKEN:
			return "X"
		return "x3"

	func _right_text() -> String:
		if state == S_JAM:
			return "短路"
		if state == S_BROKEN:
			return "X"
		if state == S_FIRING:
			return "发射中"
		return "发射"


func _initialize() -> void:
	_out_dir = OS.get_environment("CARDS_OUT")
	call_deferred("_run")


func _print_metrics() -> void:
	var f: Font = ThemeDB.fallback_font
	for spec in [["2048", 76], ["2048", 22], ["发射", 21], ["发射", 13], ["发射", 10], ["x3", 14], ["x3", 12]]:
		var sz: Vector2 = f.get_string_size(str(spec[0]), HORIZONTAL_ALIGNMENT_LEFT, -1, int(spec[1]))
		print("[Metric] \"%s\" @%d -> %.1f x %.1f" % [spec[0], spec[1], sz.x, sz.y])
	# 现有关门几何（未缩放坐标，W=115）
	for t in [0.0, 150.0, 300.0]:
		var pr: float = clampf(t / 300.0, 0.0, 1.0)
		var eased: float = pr * pr * (3.0 - 2.0 * pr)
		var rel: float = lerpf(0.72, 0.30, eased)
		var x2: float = 115.0 * (1.0 - rel)
		print("[Metric] t=%.0fs release=%.3f x2=%.1f left_w=%.1f right_w=%.1f (screen x0.80: %.1f/%.1f)" % [
			t, rel, x2, x2 - 12.0, 115.0 - x2 - 12.0, (x2 - 12.0) * 0.8, (115.0 - x2 - 12.0) * 0.8])
	print("[Metric] peg area=%.0f  ball area(max8)=%.0f  ratio=%.2f" % [
		21.0 * PI * 49.0, 8.0 * PI * 29.16, (21.0 * PI * 49.0) / (8.0 * PI * 29.16)])


func _run() -> void:
	_print_metrics()
	if _out_dir.is_empty():
		print("[Preview] CARDS_OUT not set")
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(_out_dir)
	# 项目用 canvas_items + expand，直接放大窗口会把画布再乘一次（实测 1.39x）。
	# 预览必须 1 单位 = 1 像素，否则线脚粗细全是假的。
	get_root().content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	get_root().size = Vector2i(1860, 1000) if OS.get_environment("PREVIEW_COMPARE") != "1" else Vector2i(1240, 1000)
	await process_frame

	var gap: float = 18.0
	var scale_f: float = 3.0
	if OS.get_environment("PREVIEW_COMPARE") == "1":
		var holder2 := Node2D.new()
		get_root().add_child(holder2)
		var names2: Array = ["现状（cf86bdc 基线）", "方向 A：钢框玻璃舱", "方向 B：嵌入式仪表舱"]
		var order: Array = [2, 0, 1]
		for i in range(3):
			var dir_id: int = int(order[i])
			var bay2 := Bay.new()
			bay2.dir_id = dir_id
			bay2.state = S_IDLE
			bay2.scale = Vector2.ONE * 3.0
			bay2.position = Vector2(26.0 + float(i) * (W * 3.0 + 40.0), 76.0)
			holder2.add_child(bay2)
			var cap2 := Label.new()
			cap2.position = Vector2(26.0 + float(i) * (W * 3.0 + 40.0), 36.0)
			cap2.add_theme_font_size_override("font_size", 20)
			cap2.text = str(names2[i])
			holder2.add_child(cap2)
		for i in range(4):
			await process_frame
		await RenderingServer.frame_post_draw
		get_root().get_texture().get_image().save_png("%s/compare.png" % _out_dir)
		print("[Preview] compare saved")
		quit(0)
		return

	for dir_id in range(2):
		var holder := Node2D.new()
		holder.name = "Row%d" % dir_id
		get_root().add_child(holder)
		for s in range(5):
			var bay := Bay.new()
			bay.dir_id = dir_id
			bay.state = s
			bay.scale = Vector2.ONE * scale_f
			bay.position = Vector2(16.0 + float(s) * (W * scale_f + gap), 76.0)
			holder.add_child(bay)
		# 列标题
		var lab := Label.new()
		lab.position = Vector2(16.0, 22.0)
		lab.add_theme_font_size_override("font_size", 26)
		lab.text = ("方向 A：钢框玻璃舱" if dir_id == 0 else "方向 B：嵌入式仪表舱")
		holder.add_child(lab)
		for s in range(5):
			var cap := Label.new()
			cap.position = Vector2(16.0 + float(s) * (W * scale_f + gap), 50.0)
			cap.add_theme_font_size_override("font_size", 18)
			cap.text = str(LABELS[s])
			holder.add_child(cap)

		for i in range(4):
			await process_frame
		await RenderingServer.frame_post_draw
		var img: Image = get_root().get_texture().get_image()
		var path: String = "%s/dir_%s.png" % [_out_dir, "A" if dir_id == 0 else "B"]
		var err: int = img.save_png(path)
		print("[Preview] %s err=%d" % [path, err])
		holder.queue_free()
		await process_frame

	quit(0)
