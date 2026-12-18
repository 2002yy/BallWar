extends RefCounted
class_name ChamberDrawModel

static func build_snapshot(input: Dictionary) -> Dictionary:
	var chamber_size: Vector2 = input.get("chamber_size", Vector2.ZERO)
	var gate_height: float = float(input.get("gate_height", 0.0))
	var gate_multiplier: int = int(input.get("gate_multiplier", 2))
	var faction_color: Color = input.get("faction_color", Color.WHITE)
	var is_damaged: bool = bool(input.get("is_damaged", false))
	var is_locked: bool = bool(input.get("is_locked", false))
	var reserve_enabled: bool = bool(input.get("reserve_enabled", false))
	var reserve_income_mode: int = int(input.get("reserve_income_mode", 0))
	var construction_materials_enabled: bool = bool(input.get("construction_materials_enabled", false))
	var reserve_gate_x: float = float(input.get("reserve_gate_x", -1.0))
	var jammed_time_left: float = maxf(0.0, float(input.get("jammed_time_left", 0.0)))
	var blink: float = 0.5 + 0.5 * sin(float(input.get("status_anim_t", 0.0)) * 6.0)
	# 低特效是纯呈现开关：去掉装饰高光与额外发光，不删任何物理信息。
	var low_effect: bool = bool(input.get("low_effect", false))
	var top_h: float = 30.0
	var jammed: bool = jammed_time_left > 0.0

	var shell_color: Color = Color(0.11, 0.13, 0.17, 0.98)
	var border_color: Color = faction_color.lightened(0.12)
	var inner_color: Color = Color(0.17, 0.19, 0.24, 0.98)
	if is_damaged:
		shell_color = Color(0.14, 0.11, 0.11, 1.0)
		border_color = Color(0.86, 0.18, 0.18)
		inner_color = Color(0.10, 0.08, 0.08, 1.0)
	elif jammed:
		shell_color = Color(0.15, 0.11, 0.10, 1.0)
		border_color = Color(1.0, 0.46, 0.16)
		inner_color = Color(0.12, 0.09, 0.09, 1.0)

	var light_a: Color = Color(0.18, 0.22, 0.26)
	var light_b: Color = Color(0.18, 0.22, 0.26)
	if is_damaged:
		light_a = Color(1.0, 0.14, 0.14, 0.55 + 0.35 * blink)
		light_b = Color(0.20, 0.07, 0.07)
	elif jammed:
		light_a = Color(1.0, 0.42, 0.18, 0.58 + 0.26 * blink)
		light_b = Color(1.0, 0.78, 0.18, 0.48 + 0.22 * blink)
	elif is_locked:
		light_a = Color(1.0, 0.82, 0.20, 0.55 + 0.35 * blink)
		light_b = Color(1.0, 0.58, 0.14, 0.48 + 0.28 * blink)
	else:
		light_a = Color(faction_color.r, faction_color.g, faction_color.b, 0.56 + 0.20 * blink)
		light_b = Color(0.26, 1.0, 0.74, 0.28 + 0.12 * blink)

	var progress: float = clampf(float(input.get("game_elapsed_time", 0.0)) / maxf(0.001, float(input.get("gate_ramp_seconds", 1.0))), 0.0, 1.0)
	var eased: float = progress * progress * (3.0 - 2.0 * progress)
	var release_ratio: float = lerpf(
		float(input.get("gate_start_release_ratio", 0.72)),
		float(input.get("gate_end_release_ratio", 0.30)),
		eased
	)
	var gate_min_ratio: float = float(input.get("gate_min_ratio", 0.28))
	var x2_width: float = chamber_size.x * 0.5
	if not (is_locked or is_damaged or jammed):
		release_ratio = clampf(release_ratio, gate_min_ratio, 1.0 - gate_min_ratio)
		x2_width = chamber_size.x * (1.0 - release_ratio)

	var outer_rect: Rect2 = Rect2(Vector2.ZERO, chamber_size)
	var shell_rect: Rect2 = Rect2(Vector2(5.0, 5.0), chamber_size - Vector2(10.0, 10.0))
	var title_rect: Rect2 = Rect2(Vector2(10.0, 10.0), Vector2(chamber_size.x - 20.0, 22.0))
	var inner_rect: Rect2 = Rect2(
		Vector2(10.0, top_h + 6.0),
		Vector2(chamber_size.x - 20.0, chamber_size.y - top_h - gate_height - 18.0)
	)
	var gate_frame: Rect2 = Rect2(Vector2(8.0, chamber_size.y - gate_height - 8.0), Vector2(chamber_size.x - 16.0, gate_height + 4.0))
	var left_rect: Rect2 = Rect2(
		Vector2(10.0, chamber_size.y - gate_height - 6.0),
		Vector2(maxf(0.0, x2_width - 12.0), gate_height - 4.0)
	)
	var right_rect: Rect2 = Rect2(
		Vector2(x2_width + 2.0, chamber_size.y - gate_height - 6.0),
		Vector2(maxf(0.0, chamber_size.x - x2_width - 12.0), gate_height - 4.0)
	)
	var reserve_rect: Rect2 = Rect2()
	if reserve_enabled and reserve_income_mode == 0:
		var fire_left: float = right_rect.position.x
		var fire_right: float = right_rect.position.x + right_rect.size.x
		if reserve_gate_x > fire_left + 8.0 and reserve_gate_x < fire_right - 8.0:
			reserve_rect = Rect2(
				Vector2(reserve_gate_x, right_rect.position.y),
				Vector2(maxf(0.0, fire_right - reserve_gate_x), right_rect.size.y)
			)
			right_rect.size.x = maxf(0.0, reserve_gate_x - 2.0 - fire_left)

	var reserve_on_left: bool = reserve_enabled and reserve_income_mode == 1 and not jammed and not is_damaged
	var materials_on_left: bool = construction_materials_enabled and not jammed and not is_damaged
	var left_color: Color = Color(0.26, 0.72, 0.64) if reserve_on_left else Color(0.74, 0.92, 0.22)
	if materials_on_left:
		left_color = Color(0.94, 0.72, 0.24)
	var right_color: Color = Color(1.0, 0.64, 0.16)
	if jammed:
		left_color = Color(0.42, 0.42, 0.42)
		right_color = Color(0.42, 0.42, 0.42)
	elif is_locked:
		left_color = Color(0.42, 0.42, 0.42)
		right_color = Color(0.84, 0.54, 0.14, 0.70 + blink * 0.18)
	elif is_damaged:
		left_color = Color(0.32, 0.18, 0.18)
		right_color = Color(0.32, 0.18, 0.18)

	var left_gate_text: String = "短路" if jammed else ("X" if is_damaged else ("建材" if materials_on_left else ("储备" if reserve_on_left else ("x3" if gate_multiplier == 3 else "x2"))))
	var right_gate_text: String = "短路" if jammed else ("X" if is_damaged else ("发" if reserve_rect.has_area() else "发射"))

	# Gate font sizes adapt to available rect width so text is never clipped.
	var base_font_size: int = maxi(16, int(round(17.0 / maxf(0.5, float(input.get("scale_x", 1.0))))))
	# Left gate (multiplier "x2"/"x3") — narrower space, step down preemptively
	var left_gate_font_size: int = base_font_size
	if left_rect.size.x < 32.0:
		left_gate_font_size = mini(left_gate_font_size, 14)
	if left_rect.size.x < 26.0:
		left_gate_font_size = mini(left_gate_font_size, 12)
	# Right gate ("发射") — always wide enough, keep base size
	var right_gate_font_size: int = base_font_size
	# Gate outline: thinner 1px is enough against the dark gate background
	var gate_outline_size: int = 1

	# --- V03.3 呈现派生 ---------------------------------------------------
	# 以下全部是"怎么画"的数据，不参与任何玩法判断。四个权威状态只由
	# is_damaged / jammed / is_locked 决定；球的数量不参与（裁定：不得用
	# balls.size() 推导阶段，正常生产与控制球数量无关）。
	var display_state: String = "normal"
	if is_damaged:
		display_state = "damaged"
	elif jammed:
		display_state = "jam"
	elif is_locked:
		display_state = "locked"

	# 待发数字：铭牌右侧固定窗口，4 格。位置与尺寸都不随时间/门宽变化。
	var counter_cells: int = 4
	# 右端留 22px 空档：grid40 时左上炮台的血条会从舱体右缘探进来约 17px，
	# 数字窗贴边就会被压住（实机截图可见）。空档是给那条血条让位的。
	var counter_rect: Rect2 = Rect2(chamber_size.x - 63.0, 9.0, 41.0, 15.0)
	var counter_text: String = str(input.get("counter_text", "0"))

	# 火力比例线：分母恒定 = 本局待发上限，发射期间分子换成"本轮实际剩余"
	# （locked_remaining），不切换分母，比例才可比。
	var display_value: int = int(input.get("display_value", 0))
	var display_max: int = maxi(1, int(input.get("display_max", 1)))
	var pending_ratio: float = clampf(float(display_value) / float(display_max), 0.0, 1.0)

	# 闸座两端的固定文字槽：宽度只跟舱宽有关，跟闸片宽度无关。
	# 左槽 33 宽：容得下 "短路"@15 = 30；右槽 50.5 宽：容得下 "发射"@21 = 42。
	var gate_band_y: float = chamber_size.y - gate_height - 6.0
	var gate_band_h: float = gate_height - 4.0
	var gate_left_slot: Rect2 = Rect2(10.5, gate_band_y, 33.0, gate_band_h)
	var gate_right_slot: Rect2 = Rect2(chamber_size.x - 61.0, gate_band_y, 50.5, gate_band_h)
	var reserve_slot: Rect2 = Rect2()
	if reserve_rect.has_area():
		# The launch label and the reserve label each own their plate.
		gate_right_slot = Rect2(right_rect.position.x, gate_band_y, right_rect.size.x, gate_band_h)
		reserve_slot = Rect2(reserve_rect.position.x, gate_band_y, reserve_rect.size.x, gate_band_h)
	# 字号固定（槽宽是硬约束，与 scale_x 无关）：15 / 21。
	var gate_left_size: int = 15
	var gate_right_size: int = 21

	# 状态的结构级信号：形状 / 宽度 / 通断，不只是颜色。裁定 4 要求"禁止仅依靠
	# 颜色区分状态"，所以四个状态必须在这张表里两两不同。探针直接断言这一点。
	var state_cues: Dictionary = state_cues_for(display_state)

	return {
		"chamber_size": chamber_size,
		"gate_height": gate_height,
		"peg_radius": float(input.get("peg_radius", 0.0)),
		# 逐钉半径（与 pegs 平行）。空数组时渲染层退回统一的 peg_radius，
		# 所以旧快照仍然可用。
		"peg_radii": input.get("peg_radii", []),
		"pegs": input.get("pegs", []),
		"is_damaged": is_damaged,
		"jammed": jammed,
		"blink": blink,
		"outer_rect": outer_rect,
		"shell_rect": shell_rect,
		"title_rect": title_rect,
		"inner_rect": inner_rect,
		"gate_frame": gate_frame,
		"left_rect": left_rect,
		"right_rect": right_rect,
		"reserve_rect": reserve_rect,
		"reserve_gate_text": "储备",
		"shell_color": shell_color,
		"border_color": border_color,
		"inner_color": inner_color,
		"light_a": light_a,
		"light_b": light_b,
		"left_color": left_color,
		"right_color": right_color,
		"left_strip_color": left_color,
		"left_gate_text": left_gate_text,
		"right_gate_text": right_gate_text,
		"left_gate_font_size": left_gate_font_size,
		"right_gate_font_size": right_gate_font_size,
		"gate_outline_size": gate_outline_size,
		"x2_width": x2_width,
		# --- V03.3 呈现派生（只增不删，旧键语义全部保留） ---
		"faction_color": faction_color,
		"is_locked": is_locked,
		"low_effect": low_effect,
		"display_state": display_state,
		"counter_rect": counter_rect,
		"counter_cells": counter_cells,
		"counter_text": counter_text,
		"display_value": display_value,
		"display_max": display_max,
		"pending_ratio": pending_ratio,
		"gate_left_slot": gate_left_slot,
		"gate_right_slot": gate_right_slot,
		"reserve_slot": reserve_slot,
		"gate_left_size": gate_left_size,
		"gate_right_size": gate_right_size,
		"state_cues": state_cues,
		"own_highlight": bool(input.get("own_highlight", false)),
		"badge_visible": bool(input.get("badge_visible", false)),
	}


# 四个权威状态 → 四条互不相同的结构信号。渲染层与探针共用这一份，避免
# "渲染层偷偷只换了颜色、断言却在看另一份数据"。
static func state_cues_for(state: String) -> Dictionary:
	match state:
		"locked":
			# 发射：门缝变宽（5 → 7）+ 能量线满功率 + 计数窗显示本轮剩余。
			return {"seam_width": 7.0, "seam_dashed": false, "conduit": "solid",
				"conduit_pulse": true, "counter_dashes": false}
		"jam":
			# 短路：门缝断成三段 + 导管断流（两处缺口）+ 斜纹 + 倒计时文字。
			return {"seam_width": 5.0, "seam_dashed": true, "conduit": "broken",
				"conduit_pulse": false, "counter_dashes": false}
		"damaged":
			# 损坏：门缝完全熄灭 + 导管全灭 + 计数器变四个短横杠 + 双 "X"。
			return {"seam_width": 0.0, "seam_dashed": false, "conduit": "off",
				"conduit_pulse": false, "counter_dashes": true}
		_:
			return {"seam_width": 5.0, "seam_dashed": false, "conduit": "solid",
				"conduit_pulse": false, "counter_dashes": false}
