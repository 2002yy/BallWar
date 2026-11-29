extends SceneTree

# V03.3 控制仓呈现契约。全部断言都是纯数据或真实节点，不需要视口：
#   godot --headless --script res://scripts/tests/ChamberV033TestRunner.gd
#
# 覆盖裁定点名的五项：真实门位、极端门宽、数字容纳、四种状态、零球边界，
# 外加两条这轮新增的呈现契约（固定文字槽、逐钉半径与碰撞同源）。
#
# 这里不断言像素颜色。颜色不可判定，能判定的是"结构信号必须两两不同"、
# "渲染门位必须等于物理门位"、"最坏值必须装得下"。

const ModelScript = preload("res://scripts/ChamberDrawModel.gd")
const RendererScript = preload("res://scripts/ChamberRenderer.gd")
const ChamberScript = preload("res://scripts/ControlChamber.gd")

const W: float = 115.0
const H: float = 286.0

var _failures: int = 0
var _checks: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_gate_matches_physics()
	_test_fixed_gate_slots()
	_test_counter_fit()
	_test_state_cues()
	_test_ratio_denominator()
	_test_zero_ball_boundary()
	_test_peg_radii_match_collision()
	_test_ratio_safe_area()
	print("[ChamberV033] %s (%d checks)" % ["PASS" if _failures == 0 else "FAIL", _checks])
	quit(0 if _failures == 0 else 1)


func _check(ok: bool, label: String) -> void:
	_checks += 1
	if not ok:
		_failures += 1
	print("[ChamberV033] %s %s" % ["OK" if ok else "FAIL", label])


func _snapshot(chamber) -> Dictionary:
	return chamber._build_draw_snapshot()


# ---------------------------------------------------------------------------
# 1 真实门位：渲染层拿到的门宽必须就是物理门宽，闸片与门缝必须同源
# ---------------------------------------------------------------------------
func _test_gate_matches_physics() -> void:
	var chamber = ChamberScript.new()
	for t in [0.0, 60.0, 150.0, 240.0, 300.0]:
		chamber.set_game_elapsed_time(t)
		var snap: Dictionary = _snapshot(chamber)
		var physics: float = chamber._current_x2_width()
		var x2: float = float(snap["x2_width"])
		_check(is_equal_approx(x2, physics), "t=%.0fs 渲染门位 == 物理门位 (%.2f)" % [t, physics])

		var left: Rect2 = snap["left_rect"]
		var right: Rect2 = snap["right_rect"]
		var seat: Rect2 = snap["gate_frame"]
		_check(is_equal_approx(left.end.x + 2.0, x2), "t=%.0fs 左闸片右缘 + 2 == 门缝" % t)
		_check(is_equal_approx(right.position.x, x2 + 2.0), "t=%.0fs 右闸片左缘 == 门缝 + 2" % t)
		_check(left.size.x > 0.0 and right.size.x > 0.0, "t=%.0fs 两片闸片都有正宽度" % t)
		_check(seat.encloses(left) and seat.encloses(right), "t=%.0fs 闸片落在闸座内" % t)

	# 极端门宽：release 被钳在 [0.28, 0.72]，两端都要仍然成立
	chamber.set_game_elapsed_time(0.0)
	var narrow_left: float = float(_snapshot(chamber)["left_rect"].size.x)
	chamber.set_game_elapsed_time(300.0)
	var narrow_right: float = float(_snapshot(chamber)["right_rect"].size.x)
	_check(narrow_left > 18.0 and narrow_right > 20.0,
		"极端门宽下最窄一片仍有 %.1f / %.1f px" % [narrow_left, narrow_right])

	# 跳动/损坏/短路：门强制回到中缝，物理与渲染都必须一致
	for broken_state in ["jam", "damaged", "locked"]:
		var s: Dictionary = ModelScript.build_snapshot({
			"chamber_size": Vector2(W, H),
			"gate_height": 36.0,
			"is_damaged": broken_state == "damaged",
			"is_locked": broken_state == "locked",
			"jammed_time_left": 5.0 if broken_state == "jam" else 0.0,
			"game_elapsed_time": 300.0,
			"scale_x": 0.8,
			"gate_ramp_seconds": 300.0,
			"gate_start_release_ratio": 0.72,
			"gate_end_release_ratio": 0.30,
			"gate_min_ratio": 0.28,
		})
		_check(is_equal_approx(float(s["x2_width"]), W * 0.5), "%s 态门回到中缝" % broken_state)
	chamber.free()


# ---------------------------------------------------------------------------
# 2 固定文字槽：位置不随时间变化，最长的文案在槽里装得下
# ---------------------------------------------------------------------------
func _test_fixed_gate_slots() -> void:
	var chamber = ChamberScript.new()
	var font: Font = ThemeDB.fallback_font
	var base: Dictionary = {}
	for t in [0.0, 150.0, 300.0]:
		chamber.set_game_elapsed_time(t)
		var snap: Dictionary = _snapshot(chamber)
		var left_slot: Rect2 = snap["gate_left_slot"]
		var right_slot: Rect2 = snap["gate_right_slot"]
		if base.is_empty():
			base = {"l": left_slot, "r": right_slot}
		else:
			_check(left_slot == base["l"] and right_slot == base["r"],
				"t=%.0fs 文字槽位置与 t=0 完全一致" % t)
		_check(not left_slot.intersects(right_slot), "t=%.0fs 左右文字槽不重叠" % t)
		var seat: Rect2 = snap["gate_frame"]
		_check(seat.encloses(left_slot) and seat.encloses(right_slot),
			"t=%.0fs 文字槽落在闸座内" % t)

	# 每种状态下真正会出现的文案 × 该侧固定字号，都必须装得下
	var left_size: int = int(_snapshot(chamber)["gate_left_size"])
	var right_size: int = int(_snapshot(chamber)["gate_right_size"])
	var left_slot: Rect2 = _snapshot(chamber)["gate_left_slot"]
	var right_slot: Rect2 = _snapshot(chamber)["gate_right_slot"]
	for text_value in ["x2", "x3", "短路", "X"]:
		_check(RendererScript.gate_label_fits(font, text_value, left_slot, left_size),
			"左槽装得下 \"%s\" @%d" % [text_value, left_size])
	for text_value in ["发射", "短路", "X"]:
		_check(RendererScript.gate_label_fits(font, text_value, right_slot, right_size),
			"右槽装得下 \"%s\" @%d" % [text_value, right_size])
	chamber.free()


# ---------------------------------------------------------------------------
# 3 数字容纳：0 / 1 / 20 / 128 / 2048 / 2187 全部不许越界、不许截断
# ---------------------------------------------------------------------------
func _test_counter_fit() -> void:
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)
	var basic_max: int = GameConfig.get_max_pending_count()
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_WILD)
	var wild_max: int = GameConfig.get_max_pending_count()
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)
	_check(basic_max == 2048 and wild_max == 2187, "待发上限：基础 %d / 狂野 %d" % [basic_max, wild_max])

	var font: Font = ThemeDB.fallback_font
	var rect: Rect2 = ModelScript.build_snapshot({"chamber_size": Vector2(W, H), "gate_height": 36.0})["counter_rect"]
	_check(rect.position.x >= 9.0 and rect.end.x <= W - 9.0, "计数窗水平落在铭牌内")
	_check(rect.position.y >= 9.0 and rect.end.y <= 31.0, "计数窗垂直落在铭牌内")

	for value in [0, 1, 20, 128, 2048, 2187]:
		var metrics: Dictionary = RendererScript.counter_metrics(font, rect, 4, str(value))
		var widest: float = float(metrics["widest"])
		_check(bool(metrics["fits"]), "计数器装得下 %d（最长字形 %.1f ≤ 格宽 %.1f）" % [
			value, widest, float(metrics["cell_width"]) - 2.0])
		_check(not bool(metrics["truncated"]) and str(metrics["digits"]) == str(value),
			"计数器不截断 %d" % value)

	# 被替换掉的旧写法：76px 一定会越界，这是这次改动的起因，留作回归。
	var legacy_width: float = font.get_string_size("2187", HORIZONTAL_ALIGNMENT_LEFT, -1, 76).x
	_check(legacy_width > W, "旧的 76px 待发数字仍然越界（%.0f > %.0f），不允许回退" % [legacy_width, W])


# ---------------------------------------------------------------------------
# 4 四种状态：每种状态必须有一条非颜色的结构信号，且四个组合两两不同
# ---------------------------------------------------------------------------
func _test_state_cues() -> void:
	var seen: Dictionary = {}
	for state in ["normal", "locked", "jam", "damaged"]:
		var cues: Dictionary = ModelScript.state_cues_for(state)
		var key: String = "%s|%s|%s|%s" % [
			str(cues["seam_width"]), str(cues["seam_dashed"]),
			str(cues["conduit"]), str(cues["counter_dashes"])]
		_check(not seen.has(key), "%s 的结构信号组合与其它状态不同" % state)
		seen[key] = state

	var normal: Dictionary = ModelScript.state_cues_for("normal")
	var locked: Dictionary = ModelScript.state_cues_for("locked")
	var jam: Dictionary = ModelScript.state_cues_for("jam")
	var damaged: Dictionary = ModelScript.state_cues_for("damaged")
	_check(float(normal["seam_width"]) == 5.0, "正常态门缝 5px")
	_check(float(locked["seam_width"]) > float(normal["seam_width"]),
		"发射态门缝比正常态宽（%.0f > %.0f，靠形状不靠颜色）" % [float(locked["seam_width"]), float(normal["seam_width"])])
	_check(bool(jam["seam_dashed"]) and str(jam["conduit"]) == "broken", "短路态门缝断开 + 导管断流")
	_check(float(damaged["seam_width"]) == 0.0 and str(damaged["conduit"]) == "off"
		and bool(damaged["counter_dashes"]), "损坏态门缝熄灭 + 导管全灭 + 计数器横杠")

	# 状态映射：损坏 > 短路 > 发射 > 正常，且只由这三个权威字段决定
	var expectation: Array = [
		[{"is_damaged": true}, "damaged"],
		[{"jammed_time_left": 5.0}, "jam"],
		[{"is_locked": true}, "locked"],
		[{}, "normal"],
	]
	for pair in expectation:
		var input: Dictionary = {"chamber_size": Vector2(W, H), "gate_height": 36.0}
		input.merge(pair[0])
		var snap: Dictionary = ModelScript.build_snapshot(input)
		_check(str(snap["display_state"]) == str(pair[1]),
			"display_state == %s（只由权威字段推导）" % str(pair[1]))


# ---------------------------------------------------------------------------
# 5 火力比例：分母恒定 = 本局待发上限，发射期间分子换成实际剩余
# ---------------------------------------------------------------------------
func _test_ratio_denominator() -> void:
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)
	var full: Dictionary = ModelScript.build_snapshot({
		"chamber_size": Vector2(W, H), "gate_height": 36.0,
		"counter_text": "2048", "display_value": 2048, "display_max": 2048,
	})
	_check(is_equal_approx(float(full["pending_ratio"]), 1.0), "满仓 2048/2048 = 100%")

	var firing: Dictionary = ModelScript.build_snapshot({
		"chamber_size": Vector2(W, H), "gate_height": 36.0,
		"is_locked": true, "counter_text": "12", "display_value": 12, "display_max": 2048,
	})
	# 关键：发射期间比例是 12/2048，不是 12/12。分母一旦切换，长度就没法比较了。
	_check(is_equal_approx(float(firing["pending_ratio"]), 12.0 / 2048.0),
		"发射中 12/2048 = %.4f（分母没有被换成本轮总数）" % float(firing["pending_ratio"]))

	var empty: Dictionary = ModelScript.build_snapshot({
		"chamber_size": Vector2(W, H), "gate_height": 36.0,
		"counter_text": "X", "display_value": 0, "display_max": 2048, "is_damaged": true,
	})
	_check(float(empty["pending_ratio"]) == 0.0, "损坏态比例线为空")

	# 上限跟随模式：狂野 2187 时同一个 2187 才是 100%
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_WILD)
	var wild: Dictionary = ModelScript.build_snapshot({
		"chamber_size": Vector2(W, H), "gate_height": 36.0,
		"counter_text": "2187", "display_value": 2187,
		"display_max": GameConfig.get_max_pending_count(),
	})
	_check(is_equal_approx(float(wild["pending_ratio"]), 1.0), "狂野 2187/2187 = 100%")
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)


# ---------------------------------------------------------------------------
# 6 零球边界：球数不进状态推导。0 球和 8 球必须给出同一个状态与同一个数字
# ---------------------------------------------------------------------------
func _test_zero_ball_boundary() -> void:
	var empty_chamber = ChamberScript.new()
	var full_chamber = ChamberScript.new()
	root.add_child(empty_chamber)
	root.add_child(full_chamber)

	for ball in empty_chamber.balls:
		if ball != null:
			ball.free()
	empty_chamber.balls.clear()
	while full_chamber.balls.size() < GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER:
		if not full_chamber.add_control_ball():
			break

	empty_chamber.pending_count = 777
	full_chamber.pending_count = 777
	empty_chamber._update_label()
	full_chamber._update_label()

	var a: Dictionary = _snapshot(empty_chamber)
	var b: Dictionary = _snapshot(full_chamber)
	_check(empty_chamber.balls.size() == 0, "零球舱确实是 0 球")
	_check(str(a["display_state"]) == str(b["display_state"]), "0 球与 8 球的状态一致（不伪造第五态）")
	_check(str(a["counter_text"]) == "777" and str(b["counter_text"]) == "777",
		"0 球与 8 球的待发数字一致")
	_check(a["state_cues"] == b["state_cues"], "0 球与 8 球的结构信号一致")

	# 球数只出现在辅助行里
	_check(empty_chamber.ball_label.text.contains("0"), "0 球时辅助行显示 0 球：%s" % empty_chamber.ball_label.text)
	_check(full_chamber.ball_label.text.contains(str(GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER)),
		"8 球时辅助行显示 8 球：%s" % full_chamber.ball_label.text)

	empty_chamber.free()
	full_chamber.free()


# ---------------------------------------------------------------------------
# 7 逐钉半径与碰撞同源：贴墙的 4 排钉画大了就会探出舱体
# ---------------------------------------------------------------------------
func _test_peg_radii_match_collision() -> void:
	var chamber = ChamberScript.new()
	root.add_child(chamber)
	var snap: Dictionary = _snapshot(chamber)
	var pegs: Array = snap["pegs"]
	var radii: Array = snap["peg_radii"]
	_check(radii.size() == pegs.size() and pegs.size() > 0, "逐钉半径与钉坐标一一对应（%d）" % pegs.size())

	var embedded: int = 0
	var interior: int = 0
	var overflow: int = 0
	for i in range(pegs.size()):
		var p: Vector2 = pegs[i]
		var r: float = float(radii[i])
		if is_equal_approx(r, ControlChamber.PEG_RADIUS * 0.5):
			embedded += 1
		elif is_equal_approx(r, ControlChamber.PEG_RADIUS):
			interior += 1
		if p.x - r < 0.0 or p.x + r > W:
			overflow += 1
	_check(embedded > 0 and interior > 0, "既有嵌入钉也有舱内钉（%d / %d）" % [embedded, interior])
	_check(overflow == 0, "没有一颗钉画到舱体外面（越界 %d 颗）" % overflow)
	chamber.free()


# ---------------------------------------------------------------------------
# 8 比例线安全区：轨道右端必须与数字窗右端同一条边，满火力 100% 不越界
# ---------------------------------------------------------------------------
# 这条是回归护栏。grid40/60 下左上炮台的血条从舱体右缘探入约 17px：
# 轨道只要贴到 W-9，满火力的 100% 填充就会被压在血条下面（实机截图可见）。
# 几何从 ChamberRenderer.ratio_geometry 取，与绘制同源。
func _test_ratio_safe_area() -> void:
	for w in [86.0, 88.0, 92.0, 115.0]:
		var size: Vector2 = Vector2(w, H)
		var snap: Dictionary = ModelScript.build_snapshot({
			"chamber_size": size, "gate_height": 36.0,
			"counter_text": "2048", "display_value": 2048, "display_max": 2048,
		})
		var counter: Rect2 = snap["counter_rect"]
		var geo: Dictionary = RendererScript.ratio_geometry(size, 1.0)
		var track: Rect2 = geo["track"]
		_check(is_equal_approx(track.end.x, counter.end.x),
			"宽 %.0f：轨道右端 %.1f == 数字窗右端 %.1f（同一条安全边）" % [w, track.end.x, counter.end.x])
		_check(float(geo["fill_width"]) <= track.size.x + 0.001,
			"宽 %.0f：满火力填充 %.1f 不超出轨道 %.1f" % [w, float(geo["fill_width"]), track.size.x])
		_check(is_equal_approx(float(geo["safe_margin"]), w - track.end.x),
			"宽 %.0f：安全区余量实际 %.1f" % [w, w - track.end.x])

	# 比例线性：填充 = 轨道宽 × 比例，不因为缩短轨道而失真。
	var half: Dictionary = RendererScript.ratio_geometry(Vector2(92.0, H), 0.5)
	var full: Dictionary = RendererScript.ratio_geometry(Vector2(92.0, H), 1.0)
	var track_w: float = float(full["track"].size.x)
	_check(is_equal_approx(float(half["fill_width"]), track_w * 0.5), "50% 填充 = 半条轨道")
	_check(float(RendererScript.ratio_geometry(Vector2(92.0, H), 0.0)["fill_width"]) == 0.0,
		"0% 不画填充")

