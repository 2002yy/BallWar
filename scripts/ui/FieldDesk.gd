extends Control

# Field maps retain their own rules. Inspecting a row opens the existing
# read-only sheet and never changes the seat issuing orders.
const Glass = preload("res://scripts/ui/CourtGlass.gd")
const Body = preload("res://assets/ui/fonts/Body.tres")
const Bold = preload("res://assets/ui/fonts/Strong.tres")
const Guide = preload("res://scripts/FormalPlaySetupPanel.gd")
const PAPER := Color("#e7f2f7")
const QUIET := Color("#a8bfce")
const MINT := Color("#95e6d7")
const TIPS := {
	MapRules.CLASSIC_PLAINS: ["观察两侧边界", "再决定是否蓄火"],
	MapRules.BORDER_FACILITY: ["命中中立设施", "夺取左右据点"],
	MapRules.BORDER_FORTRESS: ["利用永久墙反弹", "绕开正面防线"],
	MapRules.HEXAGON_6: ["两翼同时受压时", "可向一侧提议停战"],
	MapRules.OCTAGON_8: ["留意两侧消耗", "蓄火后集中释放"],
	MapRules.BRIDGEHEADS: ["向远邻求援", "合围共同目标"],
	MapRules.STRATEGIC_CROSSROADS: ["击破暖色闸门", "争夺中央空地"],
	MapRules.FOUR_NATIONS: ["查看各国开局", "按资源安排发展"],
	MapRules.CENTRAL_CITADEL: ["留意环形射界", "控制两翼火力"],
	MapRules.THRONE: ["攻占中央九格", "连续守住 30 秒"],
}

var panel
var left := Glass.new()
var right := Glass.new()
var rows: Array[Button] = []
var seats: Array[int] = []
var tips: Array
var title: String
var subject: String
var edge: float
var width: float
var pitch: float

func setup(owner_panel) -> void:
	panel = owner_panel
	name = "FieldDesk"
	mouse_filter = MOUSE_FILTER_IGNORE
	var rt = panel._main.runtime
	var id: String = rt.map_id
	tips = TIPS[id]
	var info: Array = Guide.BRIEFINGS.get(id, ["中央王座", "破门夺座"])
	title = info[0]
	subject = info[1]
	if rt.formal_config.get("scenario") == "capitals":
		title = "双都暗战"
		subject = "守卫己都"
		tips = ["确认己方阵营", "瞄准敌方都城"]
	for plate in [left, right]:
		plate.show_behind_parent = true
		add_child(plate)
	for f in rt.faction_count:
		if f == rt.human_faction:
			continue
		var button := Button.new()
		button.flat = true
		button.focus_mode = FOCUS_NONE
		button.mouse_default_cursor_shape = CURSOR_POINTING_HAND
		button.pressed.connect(panel.select_faction.bind(f))
		button.tooltip_text = "查看" + panel._faction_name(f) + "详情"
		add_child(button)
		seats.append(f)
		rows.append(button)
	for ch in rt.chambers.values():
		ch.set_court_font(Bold)
	if panel._command_live():
		panel._quick_bar.theme = Theme.new()
		panel._quick_bar.theme.default_font = Body
		panel._court_dock.activate(panel, true)
		for i in 3:
			var icon := AtlasTexture.new()
			icon.atlas = preload("res://assets/ui/court_seals.png")
			icon.region = Rect2((i + 4) % 3 * 128, (i + 4) / 3 * 128, 128, 128)
			icon.filter_clip = true
			var action: Button = panel._quick_direction_buttons[i]
			action.icon = icon
			action.add_theme_constant_override("icon_max_width", 16)

func refresh() -> void:
	var main = panel._main
	var rt = main.runtime
	var orders = panel.field_orders
	visible = not (main.is_game_over or panel._faction_popup.visible or panel.settlement.visible \
		or orders.mode != orders.Mode.CLOSED or main._construction_faction >= 0 or main._local_gravity_target_faction >= 0)
	if not visible:
		return
	size = panel._view_size
	var margin := size.x
	for rect in main._chamber_screen_rects():
		margin = minf(margin, minf(rect.position.x, size.x - rect.end.x))
	edge = clampf(floorf(margin) - 202, 12, rt.current_layout.field_edge)
	width = minf(182, floorf(margin) - edge - 12)
	if width < 120:
		hide()
		return
	var me: int = rt.human_faction
	var joint: bool = me >= 0 and rt.diplomacy != null and panel.joint_banner.reserves_notice(rt.diplomacy, me, main.match_tick)
	left.fit(Rect2(edge, 96, width, 178), Glass.TITANIUM)
	left.visible = not joint
	pitch = minf(68, floorf((size.y - 248) / rows.size()))
	right.fit(Rect2(size.x - edge - width, 96, width, 54 + rows.size() * pitch), Glass.TITANIUM)
	var events = main._hud_ref("event_log_label")
	right.visible = panel._compact and not panel._expanded and not (is_instance_valid(events) and events.visible)
	for i in rows.size():
		var row := rows[i]
		row.visible = right.visible
		row.position = right.position + Vector2(7, 43 + pitch * i)
		row.size = Vector2(width - 14, pitch)
	queue_redraw()

func _text(value: String, x: float, y: float, px: int, color: Color, bold := false, align_right := false) -> void:
	draw_string(Bold if bold else Body, Vector2(x, y), value, HORIZONTAL_ALIGNMENT_RIGHT if align_right else HORIZONTAL_ALIGNMENT_LEFT, width - 24, px, color)

func _draw() -> void:
	if not is_instance_valid(panel._main) or not is_instance_valid(panel._main.game_layer):
		return
	var rt = panel._main.runtime
	var narrow := width < 155
	if left.visible:
		var x := edge + 12
		_text(title, x, 127, 18 if narrow else 20, PAPER, true)
		_text(subject, x, 153, 15, MINT, true)
		draw_line(Vector2(x, 166), Vector2(edge + width - 12, 166), Color("#435966"))
		var guide := 12 if narrow else 15
		for i in 2:
			_text(tips[i], x, 190 + 22 * i, guide, QUIET)
		var f: int = rt.human_faction if panel._command_live() else rt.observed_faction
		if f >= 0 and f < rt.faction_count:
			var label := "我方" if panel._command_live() else "观察"
			_text(label + " · " + panel._faction_name(f), x, 247, guide, GameConfig.faction_color(f).lightened(0.42), true)
			if not narrow and panel._faction_name(f).length() <= 2:
				_text("%d 格" % rt.battlefield.owner_counts[f], x, 247, 14, PAPER, false, true)
	if not right.visible:
		return
	var start := right.position.x + 12
	_text("主炮耐久", start, 127, 16 if narrow else 18, PAPER, true)
	if not narrow:
		_text("查看详情", start, 126, 13, QUIET, false, true)
	for i in rows.size():
		var f := seats[i]
		var gun = rt.turrets.get(f)
		if not is_instance_valid(gun):
			continue
		var color := GameConfig.faction_color(f).lightened(0.36)
		var y := rows[i].position.y + pitch * 0.5
		var alive: bool = not rt.turret_roster.live_ids(f).is_empty()
		var hp: int = maxi(0, gun.health)
		var status := "%d / %d" % [hp, gun.max_health] if not gun.is_destroyed else ("副炮" if alive else "出局")
		_text(panel._faction_name(f), start, y, 14 if narrow else 16, color if alive else QUIET, true)
		_text(status, start, y, 12 if narrow else 14, QUIET, false, true)
		var bar := Rect2(start, y + 10, width - 24, 4)
		draw_rect(bar, Color("#304452"))
		bar.size.x *= clampf(float(hp) / maxi(gun.max_health, 1), 0, 1)
		draw_rect(bar, color)
