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

var _summary: Dictionary = {}
var _meta: Dictionary = {}
var _on_close: Callable = Callable()
var _canvas: Control = null
var _dim: ColorRect = null
var _root_panel: Panel = null
var _chart: Control = null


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
		if points.size() < 1:
			draw_string(font, Vector2(plot.position.x + 16.0, plot.position.y + plot.size.y * 0.5),
				"本局没有摘要采样，无法绘制领土曲线。", HORIZONTAL_ALIGNMENT_LEFT, plot.size.x - 32.0, 14,
				Color(0.72, 0.82, 0.90))
			return
		var neutral: Array = summary.get("neutral_series", [])
		if neutral.size() >= 2:
			_draw_dashed_series(neutral, plot, duration, Color(0.55, 0.60, 0.66, 0.85))
		var factions: Array = summary.get("factions", [])
		for faction in range(factions.size()):
			var entry: Dictionary = factions[faction]
			var series: Array = entry.get("series", [])
			if series.size() < 2:
				continue
			var color: Color = GameConfig.faction_color(int(entry.get("faction", faction)))
			_draw_series(series, plot, duration, color, 2.0)
			var last: Dictionary = series[series.size() - 1]
			var last_x: float = plot.position.x + plot.size.x * float(last.get("second", 0)) / float(duration)
			var last_y: float = plot.position.y + plot.size.y * (1.0 - clampf(float(last.get("share", 0.0)), 0.0, 1.0))
			draw_circle(Vector2(last_x, last_y), 3.0, color)

	func _draw_series(series: Array, plot: Rect2, duration: int, color: Color, width: float) -> void:
		var points: PackedVector2Array = PackedVector2Array()
		for raw in series:
			var point: Dictionary = raw
			points.append(_to_plot(point, plot, duration))
		if points.size() >= 2:
			draw_polyline(points, color, width, true)

	func _draw_dashed_series(series: Array, plot: Rect2, duration: int, color: Color) -> void:
		var previous: Vector2 = Vector2.ZERO
		var has_previous: bool = false
		for raw in series:
			var point: Vector2 = _to_plot(raw, plot, duration)
			if has_previous:
				_draw_dashed_segment(previous, point, color)
			previous = point
			has_previous = true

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
	set_anchors_preset(Control.PRESET_FULL_RECT)
	_build()


func _build() -> void:
	_dim = ColorRect.new()
	_dim.color = Color(0.01, 0.02, 0.035, 1.0)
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
	_add_faction_cards()
	_add_timeline()
	_add_event_results()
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

	var meta_text: String = "%s · %s · 种子 %s · 时长 %s" % [
		str(_meta.get("play_mode_label", "正式对局")),
		str(_meta.get("map_label", "经典平原")),
		str(_meta.get("seed", "")),
		_clock(int(_summary.get("duration_seconds", 0))),
	]
	var subtitle := _label(meta_text, 12, Color(0.58, 0.72, 0.84))
	subtitle.position = Vector2(24.0, 48.0)
	subtitle.size = Vector2(640.0, 22.0)
	_root_panel.add_child(subtitle)
	var end_text: String = _end_text()
	if end_text != "":
		var end_label := _label(end_text, 12, Color(0.94, 0.80, 0.46))
		end_label.position = Vector2(24.0, 64.0)
		end_label.size = Vector2(600.0, 20.0)
		_root_panel.add_child(end_label)

	var close := Button.new()
	close.text = "关闭"
	close.focus_mode = Control.FOCUS_ALL
	close.add_theme_stylebox_override("normal", _button_style(Color(0.10, 0.16, 0.22)))
	close.add_theme_stylebox_override("hover", _button_style(Color(0.16, 0.26, 0.36)))
	close.add_theme_stylebox_override("pressed", _button_style(Color(0.10, 0.18, 0.26)))
	close.add_theme_color_override("font_color", Color(0.90, 0.95, 1.0))
	close.add_theme_font_size_override("font_size", 14)
	close.position = Vector2(PLATE_W - 104.0, 14.0)
	close.size = Vector2(80.0, 32.0)
	close.pressed.connect(_request_close)
	_root_panel.add_child(close)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		_request_close()
		accept_event()


func _request_close() -> void:
	if _on_close.is_valid():
		_on_close.call()


func _empty_state() -> void:
	var label := _label("本局没有战争回顾记录。\n旧存档不会被补造历史；新的记录只会从开始记录的那一刻出现。", 16,
		Color(0.72, 0.82, 0.90))
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.position = Vector2(40.0, 150.0)
	label.size = Vector2(maxf(320.0, PLATE_W - 80.0), 90.0)
	_root_panel.add_child(label)


func _add_chart() -> void:
	_section("领土走势", Vector2(24.0, 84.0))
	var legend_x: float = 250.0
	var factions: Array = _summary.get("factions", [])
	for faction in range(factions.size()):
		var entry: Dictionary = factions[faction]
		var name: String = "%s %.0f%%" % [
			GameConfig.faction_nickname(int(entry.get("faction", faction))),
			float(entry.get("share", 0.0)) * 100.0,
		]
		var label := _label(name, 12, GameConfig.faction_color(int(entry.get("faction", faction))))
		label.position = Vector2(legend_x, 88.0)
		label.size = Vector2(76.0, 18.0)
		_root_panel.add_child(label)
		legend_x += 78.0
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


func _add_faction_cards() -> void:
	var card_x: float = maxf(420.0, PLATE_W - 320.0)
	var card_w: float = 296.0
	var card_y: float = 102.0
	_section("阵营", Vector2(card_x, 78.0))
	var factions: Array = _summary.get("factions", [])
	for faction in range(factions.size()):
		var entry: Dictionary = factions[faction]
		var color: Color = GameConfig.faction_color(int(entry.get("faction", faction)))
		var card := Panel.new()
		card.add_theme_stylebox_override("panel", _card_style(color))
		card.position = Vector2(card_x, card_y)
		card.size = Vector2(card_w, 96.0)
		_root_panel.add_child(card)

		var name := _label(GameConfig.faction_nickname(int(entry.get("faction", faction))), 15, color)
		name.position = Vector2(12.0, 6.0)
		name.size = Vector2(120.0, 20.0)
		card.add_child(name)

		var share: float = float(entry.get("share", 0.0)) * 100.0
		var share_label := _label("%.1f%%" % share, 15, Color(0.92, 0.96, 1.0))
		share_label.position = Vector2(card_w - 74.0, 6.0)
		share_label.size = Vector2(62.0, 20.0)
		share_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		card.add_child(share_label)

		var eliminated: bool = bool(entry.get("eliminated", false))
		var status: String = ""
		if eliminated:
			status = "已淘汰 %s" % _clock(int(entry.get("eliminated_second", -1)))
		else:
			status = "存活 · 炮台生命 %d · 存活炮台 %d" % [
				int(entry.get("health", 0)), int(entry.get("live", 0)),
			]
		var status_label := _label(status, 11, Color(0.86, 0.55, 0.50) if bool(entry.get("eliminated", false)) else Color(0.62, 0.78, 0.88))
		status_label.position = Vector2(12.0, 28.0)
		status_label.size = Vector2(card_w - 24.0, 18.0)
		card.add_child(status_label)

		var invest: String = "加球 %d（-%d） · 爆炸 %d（%d 格） · 建设 %d · 设施 %d · 损毁炮台 %d" % [
			int(entry.get("balls_bought", 0)), int(entry.get("balls_spent", 0)),
			int(entry.get("blasts", 0)), int(entry.get("blast_cells", 0)),
			int(entry.get("builds", 0)), int(entry.get("facilities", 0)),
			int(entry.get("turrets_lost", 0)),
		]
		var invest_label := _label(invest, 10, Color(0.70, 0.82, 0.90))
		invest_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		invest_label.position = Vector2(12.0, 48.0)
		invest_label.size = Vector2(card_w - 24.0, 44.0)
		card.add_child(invest_label)
		card_y += 104.0


func _add_timeline() -> void:
	var bottom: float = PLATE_H - 40.0
	var list_top: float = 402.0
	var list_height: float = maxf(90.0, bottom - list_top - 40.0)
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
			row_text += " · %s" % GameConfig.faction_nickname(faction)
		var detail: String = str(entry.get("detail", ""))
		if detail != "":
			row_text += " · %s" % _friendly_detail(str(entry.get("kind", "")), detail)
		var row := _label(row_text, 11, color)
		row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.custom_minimum_size = Vector2(list_width - 18.0, 0.0)
		column.add_child(row)


func _add_event_results() -> void:
	var card_x: float = maxf(420.0, PLATE_W - 320.0)
	var card_w: float = 296.0
	var y: float = 102.0 + 104.0 * 4.0 + 8.0
	_section("全局事件", Vector2(card_x, y))
	y += 22.0
	var events: Array = _summary.get("events", [])
	var lines: Array = []
	for raw in events:
		var entry: Dictionary = raw
		var kind: String = str(entry.get("kind", ""))
		var event_name: String = SummaryScript.event_label(str(entry.get("event", "")))
		if kind == "event_preview":
			lines.append([_clock(int(entry.get("second", 0))), "%s 预告" % event_name, Color(0.96, 0.78, 0.42)])
		elif kind == "event_apply":
			var payload: Dictionary = entry.get("payload", {})
			var result: String = ""
			if payload.has("changed"):
				result = " · 中立化 %d 格" % int(payload.get("changed", 0))
			elif str(payload.get("phase", "")) == "start":
				result = " · 生效"
			elif str(payload.get("phase", "")) == "end":
				result = " · 结束"
			lines.append([_clock(int(entry.get("second", 0))), "%s 生效%s" % [event_name, result], Color(0.96, 0.78, 0.42)])
		elif kind == "event_reward":
			var faction: int = int(entry.get("faction", -1))
			var who: String = GameConfig.faction_nickname(faction) if faction >= 0 else "系统"
			lines.append([_clock(int(entry.get("second", 0))),
				"%s %s · %s" % [who, event_name, _status_label(str(entry.get("status", "")))],
				Color(0.72, 0.84, 0.92)])
	if lines.is_empty():
		lines.append(["", "本局没有全局事件记录。", Color(0.66, 0.78, 0.88)])
	var max_lines: int = 4
	for index in range(mini(lines.size(), max_lines)):
		var line: Array = lines[index]
		var text: String = ("%s  %s" % [line[0], line[1]]) if line[0] != "" else str(line[1])
		var label := _label(text, 11, line[2])
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.position = Vector2(card_x, y)
		label.size = Vector2(card_w, 26.0)
		_root_panel.add_child(label)
		y += 26.0
	if lines.size() > max_lines:
		var more := _label("另有 %d 条事件记录" % (lines.size() - max_lines), 10, Color(0.62, 0.74, 0.84))
		more.position = Vector2(card_x, y)
		more.size = Vector2(card_w, 18.0)
		_root_panel.add_child(more)


func _add_notes() -> void:
	var notes: Array = []
	var warnings: Array = _summary.get("warnings", [])
	if warnings.has("recording_started_late"):
		notes.append("记录从 %s 开始，此前没有历史。" % _clock(int(_summary.get("recording_started_second", 0))))
	if warnings.has("summaries_compacted"):
		notes.append("有 %d 条普通摘要被压缩，曲线可能缺少部分采样；关键事件完整保留。" % int(_summary.get("compacted", 0)))
	if warnings.has("no_summary"):
		notes.append("本局没有摘要采样，只有关键事件。")
	notes.append("只读页面：打开、关闭或切换都不会改变对局。曲线来自战报摘要，不推断因果。")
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
	var faction: int = int(end.get("faction", -1))
	var who: String = GameConfig.faction_nickname(faction) if faction >= 0 else "未知阵营"
	return "终局 · %s 获胜 · %s" % [who, _clock(int(end.get("second", 0)))]


func _friendly_detail(kind: String, detail: String) -> String:
	if kind == "event_apply" and detail.contains("changed="):
		return "changed=%s" % detail.get_slice("changed=", 1)
	return detail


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
	style.bg_color = Color(0.045, 0.065, 0.09, 0.985)
	style.border_color = Color(0.22, 0.34, 0.45, 0.95)
	style.set_border_width_all(1)
	style.set_corner_radius_all(10)
	style.shadow_color = Color(0.0, 0.0, 0.0, 0.45)
	style.shadow_size = 18
	return style


func _card_style(color: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.06, 0.09, 0.12, 0.96)
	style.border_color = color.darkened(0.35)
	style.set_border_width_all(1)
	style.border_width_left = 3
	style.set_corner_radius_all(6)
	return style


func _button_style(color: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.border_color = Color(0.32, 0.46, 0.58, 0.9)
	style.set_border_width_all(1)
	style.set_corner_radius_all(5)
	return style
