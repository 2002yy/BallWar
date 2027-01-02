extends Control
class_name WarReviewPage

# G5-D2 read-only war review page. It renders a WarReviewSummary snapshot and
# never touches runtime, RNG or any simulation object. Opening, closing or
# switching this page cannot change match state.

const SummaryScript = preload("res://scripts/WarReviewSummary.gd")

const DESIGN_SIZE := Vector2(1120.0, 720.0)
const PLATE_MARGIN: float = 40.0
const PLATE_W: float = 1040.0
const PLATE_H: float = 664.0
const CHART_HEIGHT: float = 240.0
const SUMMARY_GAP_SECONDS: int = 45

var _summary: Dictionary = {}
var _meta: Dictionary = {}
var _on_close: Callable = Callable()


func _faction_label(faction: int) -> String:
	var sides: Dictionary = _meta.get("court_sides", {})
	if sides.has(faction):
		return sides[faction]
	var names = _meta.get("faction_names", {})
	if names is Dictionary:
		if (names as Dictionary).has(faction):
			return str((names as Dictionary)[faction])
		if (names as Dictionary).has(str(faction)):
			return str((names as Dictionary)[str(faction)])
	return GameConfig.faction_nickname(faction)
var _canvas: Control = null
var _dim: ColorRect = null
var _root_panel: Panel = null
var _chart: Control = null
var _close_button: Button = null


class Chart extends Control:
	var summary: Dictionary = {}

	func _draw() -> void:
		var rect: Rect2 = Rect2(Vector2.ZERO, size)
		draw_rect(rect, Color(0.035, 0.055, 0.075, 0.96), true)
		draw_rect(rect, Color(0.20, 0.30, 0.40, 0.9), false, 1.0)
		var font: Font = ThemeDB.fallback_font
		var duration: int = maxi(1, int(summary.get("duration_seconds", 1)))
		var plot: Rect2 = Rect2(Vector2(34.0, 12.0), Vector2(size.x - 46.0, size.y - 34.0))
		for step in range(1, 4):
			var y: float = plot.position.y + plot.size.y * float(step) / 4.0
			draw_line(Vector2(plot.position.x, y), Vector2(plot.end.x, y), Color(0.22, 0.32, 0.42, 0.55), 1.0)
			draw_string(font, Vector2(4.0, y + 4.0), "%d%%" % (100 - step * 25),
				HORIZONTAL_ALIGNMENT_LEFT, 28.0, 10, Color(0.55, 0.68, 0.80))
		var tick_seconds: int = 60 if duration <= 420 else 120
		var second: int = 0
		while second <= duration:
			var x: float = plot.position.x + plot.size.x * float(second) / float(duration)
			draw_line(Vector2(x, plot.position.y), Vector2(x, plot.end.y), Color(0.18, 0.27, 0.36, 0.45), 1.0)
			draw_string(font, Vector2(x - 12.0, size.y - 8.0), "%d:%02d" % [second / 60, second % 60],
				HORIZONTAL_ALIGNMENT_LEFT, 36.0, 10, Color(0.55, 0.68, 0.80))
			second += tick_seconds
		var points: Array = summary.get("summary_points", [])
		if points.is_empty():
			draw_string(font, Vector2(plot.position.x + 16.0, plot.position.y + plot.size.y * 0.5),
				"本局没有摘要采样，无法绘制领土曲线。", HORIZONTAL_ALIGNMENT_LEFT, plot.size.x - 32.0, 14,
				Color(0.72, 0.82, 0.90))
			return
		var neutral: Array = summary.get("neutral_series", [])
		_draw_dashed_series(neutral, plot, duration, Color(0.55, 0.60, 0.66, 0.85))
		var factions: Array = summary.get("factions", [])
		for faction in range(factions.size()):
			var entry: Dictionary = factions[faction]
			var series: Array = entry.get("series", [])
			if series.is_empty():
				continue
			_draw_series(series, plot, duration, GameConfig.faction_color(int(entry.get("faction", faction))))

	func _draw_series(series: Array, plot: Rect2, duration: int, color: Color) -> void:
		for segment in _segments(series):
			var points: PackedVector2Array = PackedVector2Array()
			for raw in segment:
				points.append(_to_plot(raw, plot, duration))
			if points.size() >= 2:
				draw_polyline(points, color, 2.0, true)
			if not points.is_empty():
				# A single sample is a real point, not an empty chart.
				draw_circle(points[points.size() - 1], 3.0, color)

	func _draw_dashed_series(series: Array, plot: Rect2, duration: int, color: Color) -> void:
		for segment in _segments(series):
			for index in range(1, segment.size()):
				var from: Vector2 = _to_plot(segment[index - 1], plot, duration)
				var to: Vector2 = _to_plot(segment[index], plot, duration)
				_draw_dashed_segment(from, to, color)
			if segment.size() == 1:
				draw_circle(_to_plot(segment[0], plot, duration), 2.0, color)

	func _segments(series: Array) -> Array:
		var out: Array = []
		var current: Array = []
		var previous_second: int = -100000
		for raw in series:
			var point: Dictionary = raw
			var second: int = int(point.get("second", 0))
			if not current.is_empty() and second - previous_second > SUMMARY_GAP_SECONDS:
				out.append(current)
				current = []
			current.append(point)
			previous_second = second
		if not current.is_empty():
			out.append(current)
		return out

	func _draw_dashed_segment(from: Vector2, to: Vector2, color: Color) -> void:
		var distance: float = from.distance_to(to)
		if distance <= 0.001:
			return
		var direction: Vector2 = (to - from) / distance
		var offset: float = 0.0
		while offset < distance:
			var length: float = minf(6.0, distance - offset)
			draw_line(from + direction * offset, from + direction * (offset + length), color, 1.0, true)
			offset += 10.0

	func _to_plot(point: Dictionary, plot: Rect2, duration: int) -> Vector2:
		var x: float = plot.position.x + plot.size.x * clampf(float(point.get("second", 0)) / float(duration), 0.0, 1.0)
		var y: float = plot.position.y + plot.size.y * (1.0 - clampf(float(point.get("share", 0.0)), 0.0, 1.0))
		return Vector2(x, y)


func setup(summary: Dictionary, meta: Dictionary, on_close: Callable) -> void:
	_summary = summary
	_meta = meta
	_on_close = on_close
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build()


func _build() -> void:
	_dim = ColorRect.new()
	_dim.color = Color(0.055, 0.078, 0.105, 0.88)
	_dim.position = Vector2.ZERO
	_dim.size = DESIGN_SIZE
	_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_dim)

	_canvas = Control.new()
	_canvas.name = "ReviewCanvas"
	_canvas.size = DESIGN_SIZE
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_canvas)
	_root_panel = Panel.new()
	_root_panel.name = "ReviewPlate"
	_root_panel.add_theme_stylebox_override("panel", _plate_style())
	_root_panel.position = Vector2(PLATE_MARGIN, 28.0)
	_root_panel.size = Vector2(PLATE_W, PLATE_H)
	_root_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_canvas.add_child(_root_panel)
	_layout()
	resized.connect(_layout)

	_add_header()
	if not bool(_summary.get("has_history", false)):
		_empty_state()
		return
	_add_chart()
	_add_right_column()
	_add_timeline()
	_add_notes()


func _layout() -> void:
	var view: Vector2 = size
	if view.x <= 0.0 or view.y <= 0.0:
		view = DESIGN_SIZE
	var factor: float = minf(view.x / DESIGN_SIZE.x, view.y / DESIGN_SIZE.y)
	if _dim != null:
		_dim.position = Vector2.ZERO
		_dim.size = view
	if _canvas != null:
		_canvas.scale = Vector2(factor, factor)
		_canvas.position = (view - DESIGN_SIZE * factor) * 0.5


func _add_header() -> void:
	var title := _label("战争回顾", 26, Color(0.93, 0.96, 1.0))
	title.position = Vector2(22.0, 12.0)
	title.size = Vector2(320.0, 36.0)
	_root_panel.add_child(title)

	var meta_text: String = "%s · %s · 种子 %s · 时长 %s · %s" % [
		str(_meta.get("play_mode_label", "正式对局")),
		str(_meta.get("map_label", "经典平原")),
		str(_meta.get("seed", "")),
		_clock(int(_summary.get("duration_seconds", 0))),
		_sample_text(),
	]
	var subtitle := _label(meta_text, 12, Color(0.58, 0.72, 0.84))
	subtitle.position = Vector2(24.0, 48.0)
	subtitle.size = Vector2(640.0, 22.0)
	_root_panel.add_child(subtitle)
	var end_text: String = _end_text()
	if end_text != "":
		var end_label := _label(end_text, 12, Color(0.94, 0.80, 0.46))
		end_label.position = Vector2(24.0, 66.0)
		end_label.size = Vector2(600.0, 20.0)
		_root_panel.add_child(end_label)

	_close_button = Button.new()
	_close_button.text = "关闭"
	_close_button.focus_mode = Control.FOCUS_ALL
	_close_button.add_theme_stylebox_override("normal", _button_style(Color(0.10, 0.16, 0.22)))
	_close_button.add_theme_stylebox_override("hover", _button_style(Color(0.16, 0.26, 0.36)))
	_close_button.add_theme_stylebox_override("pressed", _button_style(Color(0.10, 0.18, 0.26)))
	_close_button.add_theme_color_override("font_color", Color(0.90, 0.95, 1.0))
	_close_button.add_theme_font_size_override("font_size", 14)
	_close_button.position = Vector2(PLATE_W - 104.0, 14.0)
	_close_button.size = Vector2(80.0, 32.0)
	_close_button.pressed.connect(_request_close)
	_root_panel.add_child(_close_button)


func offer_rematch(action: Callable) -> void:
	var replay := Button.new()
	replay.name = "Rematch"
	replay.text = "同配置再战"
	replay.position = Vector2(PLATE_W - 244, 14)
	replay.size = Vector2(126, 32)
	replay.add_theme_stylebox_override("normal", _button_style(Color("#245c64")))
	replay.pressed.connect(action, CONNECT_DEFERRED | CONNECT_ONE_SHOT)
	_root_panel.add_child(replay)
	_close_button.text = "看战场"


func _sample_text() -> String:
	var last: int = int(_summary.get("last_summary_second", -1))
	if last < 0:
		return "尚无采样"
	return "最近采样 %s" % _clock(last)


func _request_close() -> void:
	if _on_close.is_valid():
		_on_close.call()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		_request_close()
		accept_event()


func _empty_state() -> void:
	var label := _label("本局没有战争回顾记录。\n旧存档不会被补造历史；新的记录只会从开始记录的那一刻出现。", 16,
		Color(0.72, 0.82, 0.90))
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.position = Vector2(40.0, 150.0)
	label.size = Vector2(maxf(320.0, PLATE_W - 80.0), 90.0)
	_root_panel.add_child(label)


func _add_chart() -> void:
	_section("领土走势", Vector2(24.0, 84.0))
	var legend_x: float = 128.0
	var factions: Array = _summary.get("factions", [])
	var legend_step: float = minf(90.0, 592.0 / (factions.size() + 1))
	for faction in range(factions.size()):
		var entry: Dictionary = factions[faction]
		var share_text: String = "未采样"
		if bool(entry.get("sampled", false)):
			share_text = "%.0f%%" % (float(entry.get("share", 0.0)) * 100.0)
		var name: String = "%s %s" % [
			_faction_label(int(entry.get("faction", faction))),
			share_text,
		]
		var label := _label(name, 12, GameConfig.faction_color(int(entry.get("faction", faction))).lightened(0.16))
		label.clip_text = true
		label.position = Vector2(legend_x, 88.0)
		label.size = Vector2(legend_step - 2.0, 18.0)
		_root_panel.add_child(label)
		legend_x += legend_step
	var neutral_share: float = 0.0
	var neutral: Array = _summary.get("neutral_series", [])
	if not neutral.is_empty():
		neutral_share = float(neutral[neutral.size() - 1].get("share", 0.0))
	var neutral_label := _label("中立 %.0f%%" % (neutral_share * 100.0), 12, Color(0.62, 0.68, 0.74))
	neutral_label.position = Vector2(legend_x, 88.0)
	neutral_label.size = Vector2(90.0, 18.0)
	_root_panel.add_child(neutral_label)

	_chart = Chart.new()
	_chart.name = "TerritoryChart"
	_chart.summary = _summary
	_chart.position = Vector2(24.0, 110.0)
	_chart.size = Vector2(maxf(360.0, PLATE_W - 360.0), CHART_HEIGHT)
	_root_panel.add_child(_chart)


func _add_right_column() -> void:
	var scroll := ScrollContainer.new()
	scroll.name = "FactionScroll"
	scroll.position = Vector2(PLATE_W - 320.0, 78.0)
	scroll.size = Vector2(296.0, PLATE_H - 78.0 - 36.0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_root_panel.add_child(scroll)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 6)
	scroll.add_child(column)

	var section := _label("阵营", 13, Color(0.62, 0.82, 0.92))
	column.add_child(section)
	var factions: Array = _summary.get("factions", [])
	for faction in range(factions.size()):
		column.add_child(_faction_card(factions[faction]))
	column.add_child(_label("全局事件", 13, Color(0.62, 0.82, 0.92)))
	for line in _event_lines():
		var label := _label(str(line[0]), 11, line[1])
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.custom_minimum_size = Vector2(276.0, 0.0)
		column.add_child(label)


func _faction_card(entry: Dictionary) -> Control:
	var color: Color = GameConfig.faction_color(int(entry.get("faction", 0)))
	var card := Panel.new()
	card.add_theme_stylebox_override("panel", _card_style(color))
	card.custom_minimum_size = Vector2(276.0, 100.0)
	var faction := int(entry.get("faction", 0))
	var identity := _faction_label(faction)
	if _meta.has("court_sides"):
		identity += " · " + str(_meta.faction_names[faction])
	var name := _label(identity, 15, color)
	name.position = Vector2(12.0, 6.0)
	name.size = Vector2(180.0, 20.0)
	name.clip_text = true
	card.add_child(name)

	var sampled: bool = bool(entry.get("sampled", false))
	var share_text: String = "%.1f%%" % (float(entry.get("share", 0.0)) * 100.0) if sampled else "未采样"
	var share_label := _label(share_text, 15, Color(0.92, 0.96, 1.0))
	share_label.position = Vector2(200.0, 6.0)
	share_label.size = Vector2(62.0, 20.0)
	share_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	card.add_child(share_label)

	var eliminated: bool = bool(entry.get("eliminated", false))
	var status: String = ""
	if eliminated:
		var eliminated_second: int = int(entry.get("eliminated_second", -1))
		status = "已淘汰 %s" % _clock(eliminated_second) if eliminated_second >= 0 else "已淘汰 · 时间未记录"
	elif sampled and int(entry.get("faction", -1)) == 0 and _summary.get("end", {}).get("fallen", false):
		status = "王城已陷 · 剩余炮台 %d 座 · 共 %d 血" % [entry.live, entry.health]
	elif sampled:
		status = "存活 · 炮台生命 %d · 存活炮台 %d" % [
			int(entry.get("health", 0)), int(entry.get("live", 0)),
		]
	else:
		status = "状态未记录"
	var status_label := _label(status, 11,
		Color(0.86, 0.55, 0.50) if eliminated else Color(0.62, 0.78, 0.88))
	status_label.position = Vector2(12.0, 28.0)
	status_label.size = Vector2(252.0, 18.0)
	card.add_child(status_label)

	var prefix: String = "记录起点后 · " if bool(_summary.get("partial_history", false)) else ""
	var invest_a: String = "%s加球 %d（-%d） · 爆炸 %d（-%d / %d 格）" % [
		prefix,
		int(entry.get("balls_bought", 0)), int(entry.get("balls_spent", 0)),
		int(entry.get("blasts", 0)), int(entry.get("blast_spent", 0)), int(entry.get("blast_cells", 0)),
	]
	var invest_a_label := _label(invest_a, 10, Color(0.70, 0.82, 0.90))
	invest_a_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	invest_a_label.position = Vector2(12.0, 48.0)
	invest_a_label.size = Vector2(252.0, 24.0)
	card.add_child(invest_a_label)

	var invest_b: String = "建设 %d（-%d） · 设施 %d · 损毁炮台 %d" % [
		int(entry.get("builds", 0)), int(entry.get("build_spent", 0)),
		int(entry.get("facilities", 0)), int(entry.get("turrets_lost", 0)),
	]
	var invest_b_label := _label(invest_b, 10, Color(0.70, 0.82, 0.90))
	invest_b_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	invest_b_label.position = Vector2(12.0, 72.0)
	invest_b_label.size = Vector2(252.0, 22.0)
	card.add_child(invest_b_label)
	return card


func _event_lines() -> Array:
	var lines: Array = []
	var events: Array = _summary.get("events", [])
	for raw in events:
		var entry: Dictionary = raw
		var kind: String = str(entry.get("kind", ""))
		var event_name: String = SummaryScript.event_label(str(entry.get("event", "")))
		var payload: Dictionary = entry.get("payload", {})
		if kind == "event_preview":
			lines.append(["%s  %s 预告" % [_clock(int(entry.get("second", 0))), event_name],
				Color(0.96, 0.78, 0.42)])
		elif kind == "event_apply":
			var phase: String = str(payload.get("phase", ""))
			var text: String = ""
			if phase == "start":
				text = "%s  %s 开始" % [_clock(int(entry.get("second", 0))), event_name]
			elif phase == "end":
				var reason: String = str(payload.get("reason", ""))
				if reason == "war_end":
					text = "%s  %s 提前终止（战争结束）" % [_clock(int(entry.get("second", 0))), event_name]
				else:
					text = "%s  %s 结束" % [_clock(int(entry.get("second", 0))), event_name]
			else:
				text = "%s  %s 生效" % [_clock(int(entry.get("second", 0))), event_name]
				if payload.has("changed"):
					text += " · 中立化 %d 格" % int(payload.get("changed", 0))
				var loss_text: String = _loss_text(payload.get("loss", []))
				if loss_text != "":
					text += "\n    %s" % loss_text
			lines.append([text, Color(0.96, 0.78, 0.42)])
		elif kind == "event_reward":
			var faction: int = int(entry.get("faction", -1))
			var who: String = _faction_label(faction) if faction >= 0 else "系统"
			var status: String = str(entry.get("status", ""))
			var amount: int = int(payload.get("amount", 0))
			var tail: String = _status_label(status)
			if amount > 0 and status == "added":
				tail += " +%d" % amount
			lines.append(["%s  %s %s · %s" % [_clock(int(entry.get("second", 0))), who, event_name, tail],
				Color(0.72, 0.84, 0.92)])
	if lines.is_empty():
		lines.append(["本局没有全局事件记录。", Color(0.66, 0.78, 0.88)])
	return lines


func _loss_text(loss) -> String:
	if not loss is Array or (loss as Array).is_empty() or (loss as Array).size() > 8:
		return ""
	var parts: Array = []
	for faction in range((loss as Array).size()):
		var value: int = int((loss as Array)[faction])
		if value > 0:
			parts.append("%s -%d" % [_faction_label(faction), value])
	return " · ".join(parts)


func _add_timeline() -> void:
	var list_top: float = 402.0
	var list_height: float = maxf(90.0, PLATE_H - list_top - 40.0)
	var list_width: float = maxf(320.0, PLATE_W - 372.0)
	_section("关键事件", Vector2(24.0, 366.0))
	var scroll := ScrollContainer.new()
	scroll.position = Vector2(24.0, list_top - 22.0)
	scroll.size = Vector2(list_width, list_height)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_root_panel.add_child(scroll)
	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", 3)
	scroll.add_child(column)
	var timeline: Array = _summary.get("timeline", [])
	if timeline.is_empty():
		column.add_child(_label("没有关键事件记录。", 12, Color(0.66, 0.78, 0.88)))
	for raw in timeline:
		var entry: Dictionary = raw
		var color := Color(0.72, 0.84, 0.92)
		if str(entry.get("kind", "")) in ["event_preview", "event_apply", "event_reward"]:
			color = Color(0.96, 0.78, 0.42)
		elif str(entry.get("kind", "")) == "elimination":
			color = Color(0.92, 0.55, 0.50)
		var row_text: String = "%s  %s" % [_clock(int(entry.get("second", 0))),
			SummaryScript.kind_label(str(entry.get("kind", "")))]
		var faction: int = int(entry.get("faction", -1))
		if faction >= 0:
			row_text += " · %s" % _faction_label(faction)
		var detail: String = str(entry.get("detail", ""))
		var payload: Dictionary = entry.get("payload", {})
		var kind: String = entry.get("kind", "")
		if kind == "turret_destroyed":
			row_text += " · 主炮" if payload.get("primary", false) else " · 副炮或设施"
			var shooter: int = int(payload.get("shooter", -1))
			if shooter >= 0:
				row_text += " · %s最后一击" % _faction_label(shooter)
		elif kind in ["elimination", "facility_claim", "end"]:
			if kind == "end":
				row_text = _end_text()
		elif kind == "turret_upgrade":
			row_text += " · 升至 %d 级" % int(payload.get("level", 1))
		elif kind in ["buy_ball", "buy_blast", "build"] and payload.has("cost"):
			row_text += " · 消耗 %d%s" % [int(payload.cost), " 建材" if kind == "build" else " 储备"]
		elif detail == "campaign_won" and payload.has_all(["contribution", "joint_kill", "objective", "breaks"]):
			row_text += " · %s · %s出局 · 破防 %d 次\n%s" % [
				"联军合击" if payload.joint_kill else "合围结束", _faction_label(payload.objective),
				payload.breaks, payload.contribution]
		elif entry.get("kind") == "diplomacy" and detail in DiplomacyState.Terms.LABELS and payload.get("partner") is int:
			row_text += " 与 %s · %s" % [_faction_label(payload.partner), DiplomacyState.Terms.LABELS[detail]]
		elif detail == "settlement":
			row_text += " · 战后划界 · " + str(payload.get("outcome", ""))
		elif kind == "diplomacy":
			row_text += " · " + _diplomacy_text(payload)
		elif detail != "":
			row_text += " · %s" % _friendly_detail(str(entry.get("kind", "")), detail)
		var row := _label(row_text, 14, color)
		row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.custom_minimum_size = Vector2(list_width - 18.0, 0.0)
		column.add_child(row)


func _add_notes() -> void:
	var notes: Array = []
	var warnings: Array = _summary.get("warnings", [])
	if warnings.has("recording_started_late"):
		notes.append("记录从 %s 开始，此前没有历史。" % _clock(int(_summary.get("recording_started_second", 0))))
	if warnings.has("summaries_compacted"):
		notes.append("有 %d 条普通摘要被压缩，曲线在缺口处断开；关键事件完整保留。" % int(_summary.get("compacted", 0)))
	if warnings.has("no_summary"):
		notes.append("本局没有摘要采样，只有关键事件。")
	notes.append("曲线按战报采样绘制。查看战报不会改变对局。")
	var text: String = "  ".join(notes)
	var label := _label(text, 10, Color(0.58, 0.72, 0.82))
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.position = Vector2(24.0, PLATE_H - 30.0)
	label.size = Vector2(maxf(320.0, PLATE_W - 48.0), 24.0)
	_root_panel.add_child(label)


func _end_text() -> String:
	var end: Dictionary = _summary.get("end", {})
	if end.is_empty():
		return "对局进行中 · 战报随对局持续更新"
	if bool(end.get("draw", false)):
		return "终局 · 平局"
	if end.get("winners") is Array and not end.winners.is_empty():
		var names := PackedStringArray()
		for id in end.winners:
			if id is int and id >= 0 and id < (7 if end.get("court", false) else 6):
				names.append(_faction_label(id))
		if not names.is_empty():
			if end.get("court", false):
				return "%s · %s · %s" % [end.sub_text, "、".join(names), _clock(int(end.get("second", 0)))]
			return "双都暗战 · %s 共同获胜 · %s" % ["、".join(names), _clock(int(end.get("second", 0)))]
	var faction: int = int(end.get("faction", -1))
	var who: String = _faction_label(faction) if faction >= 0 else "未知阵营"
	return "终局 · %s 获胜 · %s" % [who, _clock(int(end.get("second", 0)))]


func _diplomacy_text(payload: Dictionary) -> String:
	var id := int(payload.get("partner", payload.get("target", payload.get("ally", payload.get("b", -1)))))
	var who := _faction_label(id) if id >= 0 else "对方"
	var foe := int(payload.get("objective", -1))
	match str(payload.get("phase", "")):
		"propose": return "邀请%s合围%s" % [who, _faction_label(foe)] if foe >= 0 else "向%s提议结盟" % who
		"accept": return "与%s合围%s" % [who, _faction_label(foe)] if foe >= 0 else "与%s结盟" % who
		"reject":
			var reason := str(payload.get("reason", ""))
			if reason.begins_with("terms_changed"): return "补偿地块变化，提案失效"
			if reason == "two_left": return "只剩两方，提案失效"
			if reason == "counter_refused": return "拒绝加价"
			return "%s拒绝提案" % who
		"proposal_expire": return "向%s的提案到期" % who
		"counter": return "要求%s加价至%d格" % [who, int(payload.get("cells", 0))]
		"ally_eliminated", "forced_dissolve": return "与%s解除盟约" % who
		"betray": return "背弃与%s的盟约" % who
		"aid": return "向%s增援%d火力" % [who, int(payload.get("fire", 0))]
		"protection_end": return "盟约保护期结束"
		"campaign_end": return "合围期满"
	return "盟约变动"


func _friendly_detail(kind: String, detail: String) -> String:
	if kind == "event_apply" and detail.contains("changed="):
		return "影响 %d 格" % int(detail.get_slice("changed=", 1))
	return "已记录" if "=" in detail else detail


func _status_label(status: String) -> String:
	match status:
		"queued":
			return "排队"
		"added":
			return "已到账"
		"pending":
			return "待发"
		"cancelled":
			return "已取消"
	return status


func _clock(seconds: int) -> String:
	if seconds < 0:
		return "--:--"
	return "%02d:%02d" % [seconds / 60, seconds % 60]


func _section(text: String, position: Vector2) -> void:
	var label := _label(text, 13, Color(0.62, 0.82, 0.92))
	label.position = position
	label.size = Vector2(220.0, 20.0)
	_root_panel.add_child(label)


func _label(text: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.55))
	label.add_theme_constant_override("outline_size", 1)
	return label


func _plate_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.094, 0.133, 0.176, 0.985)
	style.border_color = Color(0.30, 0.39, 0.48, 0.95)
	style.set_border_width_all(1)
	style.set_corner_radius_all(16)
	style.shadow_color = Color(0.0, 0.0, 0.0, 0.38)
	style.shadow_size = 20
	return style


func _card_style(color: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.14, 0.19, 0.24, 0.96)
	style.border_color = color.darkened(0.25)
	style.set_border_width_all(1)
	style.border_width_left = 3
	style.set_corner_radius_all(9)
	return style


func _button_style(color: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.border_color = Color(0.827, 0.698, 0.478, 0.85)
	style.set_border_width_all(1)
	style.set_corner_radius_all(9)
	return style
