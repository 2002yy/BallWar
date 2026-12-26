extends Control

# Read-only intelligence. A click inspects a gun, never spends or breaks a pact.
const Campaign = preload("res://scripts/AllianceCampaign.gd")
const UI = preload("res://scripts/ui/NeutralTheme.gd")
const DANGER := Color("#ff967d")
const MINT := Color("#85f5de")
const GOLD := Color("#ffda8b")
const INK := Color("#101c2a")
var panel
var alert := Button.new()
var release_fire := Button.new()
var report := {}
var pressed := []
var sources: Array[int] = []
var empty_since := {}
const DRY_TICKS := 60


func setup(owner_panel) -> void:
	panel = owner_panel
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	for button in [alert, release_fire]:
		button.focus_mode = FOCUS_NONE
		button.mouse_default_cursor_shape = CURSOR_POINTING_HAND
		UI.apply_button(button, 16)
		for state in ["normal", "hover", "pressed"]:
			var style := UI.card_style()
			style.set_corner_radius_all(4)
			style.border_width_left = 4
			style.border_width_bottom = 2
			style.bg_color = {"normal": INK, "hover": Color("#304659"), "pressed": Color("#0a1321")}[state]
			button.add_theme_stylebox_override(state, style)
		add_child(button)
	alert.button_down.connect(_capture)
	alert.pressed.connect(_inspect)
	release_fire.pressed.connect(_resume)
	hide()


func _capture() -> void:
	pressed = [report.kind, report.id] if not report.is_empty() else []


func _inspect() -> void:
	var intent := pressed
	pressed = []
	refresh()
	if visible and not report.is_empty() and intent == [report.kind, report.id]:
		panel.field_orders.inspect_gun(report.id)
		if report.kind == "renew":
			panel.field_orders._discuss()


func _resume() -> void:
	refresh()
	if visible and release_fire.visible:
		# Idempotent even if another control already resumed fire.
		panel._main.set_fire_policy(panel._ff(), int(FactionAIState.Controller.HUMAN), false)
		panel._refresh()


func _read(main, me: int) -> Dictionary:
	var rt = main.runtime
	var d: DiplomacyState = rt.diplomacy
	if not Campaign.enabled(rt):
		return {}
	var risk := -1
	var dry := -1
	for f in d.faction_count:
		if d.goal(f) == me and d.remaining(f, main.match_tick) > 0:
			sources.append(f)
		# A brief gap between chamber payouts is normal.
		if not d.are_allies(me, f) or rt.fire_system.inventory[f] > 0 or d.goal(me) < 0:
			empty_since.erase(f)
		elif not empty_since.has(f):
			empty_since[f] = main.match_tick
		if d.are_allies(me, f):
			if d.joint[f].risk >= 0 and d.ally[me] == f:
				risk = f
			elif not d.terms[me].mutual and not d.supplied[me] and main.match_tick - empty_since.get(f, main.match_tick) >= DRY_TICKS \
					and not rt.fire_system.is_stockpiling(f) and not d.holding.has(f) \
					and rt.development.reserve.balance(me) >= Campaign.aid_cost(rt, me):
				dry = f
	if risk >= 0:
		var motive := "忌惮我方扩张" if d.joint[risk].runaway else "我方兵力虚弱"
		return {"kind": "risk", "id": risk, "title": panel._faction_name(risk) + "动摇", "hint": motive, "color": DANGER}
	if not sources.is_empty():
		var id := sources[0]
		var attackers := PackedStringArray()
		for f in sources:
			attackers.append(panel._faction_name(f))
			if d.remaining(f, main.match_tick) < d.remaining(id, main.match_tick):
				id = f
		var seconds := ceili(d.remaining(id, main.match_tick) / 60.0)
		return {"kind": "siege", "id": id, "title": "%d 方合围我方" % sources.size(),
			"hint": "%s  %d 秒" % [panel._faction_name(id), seconds], "color": DANGER,
			"attackers": "、".join(attackers)}
	var partner := d.ally[me]
	if partner >= 0 and d.goal(me) >= 0 and d.remaining(me, main.match_tick) <= DiplomacyState.Terms.WINDOW \
			and DiplomacyState.Terms.reason(main, me, partner, "renew").is_empty():
		return {"kind": "renew", "id": partner, "title": panel._faction_name(partner) + "愿续约", "hint": "再战 30 秒", "color": GOLD}
	if dry >= 0:
		return {"kind": "aid", "id": dry, "title": panel._faction_name(dry) + "缺弹", "hint": "可援 8 火力", "color": MINT}
	return {}


func _style(button: Button, tint: Color, width: float, y: float, rail: Rect2) -> void:
	button.position = Vector2(rail.position.x, panel._main._view_size.y - 116) if rail.has_area() else Vector2(9, y)
	button.add_theme_font_size_override("font_size", 15 if width < 175 else 17)
	button.add_theme_color_override("font_color", tint)
	for state in ["normal", "hover", "pressed"]:
		button.get_theme_stylebox(state).border_color = tint.darkened(0.33 if state == "normal" else 0.05)
	button.size = Vector2(rail.size.x, 64) if rail.has_area() else Vector2(width, 72)


func refresh() -> void:
	sources.clear()
	report = {}
	queue_redraw()
	var w = panel.field_orders
	if not w._available() or w.mode != w.Mode.CLOSED or panel.settlement.visible or panel._faction_popup.visible:
		empty_since.clear()
		hide()
		return
	var main = panel._main
	var me: int = panel._ff()
	report = _read(main, me)
	var cabinets: Dictionary = main.runtime.current_layout.get("court_cabinets", {})
	var docked := not cabinets.is_empty()
	var left := Rect2()
	var right := Rect2()
	var width := 246.0
	if docked:
		# Fit below each rail, between the clue and details buttons.
		var center: float = main._board_screen_rect().get_center().x
		for id in cabinets:
			if id != me:
				var rect: Rect2 = cabinets[id]
				if rect.get_center().x < center:
					left = rect
				else:
					right = rect
		width = left.size.x
	else:
		for rect in main._chamber_screen_rects():
			width = minf(width, floorf(rect.position.x - 18))
	visible = (docked or width >= 82) and (not report.is_empty() or main.is_faction_stockpiling(me))
	if not visible:
		return
	alert.visible = not report.is_empty()
	if alert.visible:
		var detail: String = report.hint
		if report.kind == "siege" and width >= 205 and sources.size() <= 3:
			detail = report.attackers
		if docked:
			var short := {"risk": "动摇", "aid": "缺弹", "siege": "围攻", "renew": "续约"}
			var who: String = "%d方" % sources.size() if report.kind == "siege" else panel._faction_name(report.id)
			alert.text = who + "\n" + short[report.kind]
		elif width < 116:
			var compact := {"risk": "盟友动摇", "aid": "盟友缺弹", "siege": "%d 方围攻" % sources.size(), "renew": "愿意续约"}
			alert.text = panel._faction_name(report.id) + "\n" + compact[report.kind]
		else:
			alert.text = report.title + "\n" + detail + ("   ›" if width >= 175 else "")
		alert.tooltip_text = report.hint + "\n查看" + panel._faction_name(report.id) + "战场情报"
		if report.kind == "siege":
			alert.tooltip_text += "\n参与合围  " + report.attackers + "\n" + report.hint
		_style(alert, report.color, width, 285, right)
	release_fire.visible = main.is_faction_stockpiling(me)
	if release_fire.visible:
		var ammo: int = main.get_faction_fire_inventory(me)
		var ready: bool = main.runtime.diplomacy.orders.get(me, {}).get("siege_start", -1) >= 0
		release_fire.text = "恢复\n开火" if docked else ("%d 发\n恢复开火" if width < 116 else "库存 %d\n恢复开火") % ammo
		release_fire.tooltip_text = "解除全军保留，合围自动蓄火仍按齐射节奏进行"
		_style(release_fire, MINT if ready else GOLD, width, 368, left)


func _draw() -> void:
	if not visible or not panel.field_orders._available():
		return
	var rt = panel._main.runtime
	var me: int = panel._ff()
	var own = rt.turrets.get(me)
	if not is_instance_valid(own) or own.is_destroyed:
		return
	var center: Vector2 = own.get_global_transform_with_canvas().origin
	for f in sources:
		var gun = rt.turrets.get(f)
		if not is_instance_valid(gun) or gun.is_destroyed:
			continue
		var p: Vector2 = gun.get_global_transform_with_canvas().origin
		var direction := p.direction_to(center)
		var wing := direction.orthogonal() * 8.0
		for radius in [32, 40]:
			var tip: Vector2 = p + direction * radius
			var arrow := PackedVector2Array([tip - direction * 6 + wing, tip, tip - direction * 6 - wing])
			draw_polyline(arrow, INK, 5, true)
			draw_polyline(arrow, DANGER, 2.5, true)
	if not report.is_empty():
		var gun = rt.turrets.get(report.id)
		if is_instance_valid(gun) and not gun.is_destroyed:
			var p: Vector2 = gun.get_global_transform_with_canvas().origin
			for i in 4:
				var a := i * PI / 2.0 + 0.25
				draw_arc(p, 26, a, a + 1.05, 12, INK, 5, true)
				draw_arc(p, 26, a, a + 1.05, 12, report.color, 2.5, true)
