extends Control

# The compact desktop keeps the full console behind Details. Use its vacant
# space for shortcuts to the same gate orders and gun inspections as the map.
const Court = preload("res://scripts/RoyalCourt.gd")
const Renderer = preload("res://scripts/render/TurretRenderer.gd")
const PAPER := Color("#edf4f8")
const QUIET := Color("#afc2d1")
const MINT := Color("#94e8d6")
const ALERT := Color("#ffab8d")
const GATE_HEIGHT := 54
const ROW_HEIGHT := 48
const ROSTER_Y := 228
var hud
var panel
var gates: Array[Button] = []
var factions := {}
var _surface := StyleBoxFlat.new()
var _reserved := false
const Glass = preload("res://scripts/ui/CourtGlass.gd")
var _gates_bg := Glass.new()
var _roster_bg := Glass.new()


func setup(parent) -> void:
	hud = parent
	panel = hud.get_parent()
	mouse_filter = MOUSE_FILTER_IGNORE
	_surface.bg_color = Color("#101d28", 0.96)
	_surface.set_corner_radius_all(15)
	for bg in [_gates_bg, _roster_bg]:
		bg.show_behind_parent = true
		add_child(bg)
	for i in 3:
		var button := _row(45 + i * GATE_HEIGHT, GATE_HEIGHT)
		button.tooltip_text = "首炮起集火%s %d 秒，待发时再点撤销。九格占五格即可控制。" % [Court.GATES[i], hud.c.gate_duration() / 60]
		button.pressed.connect(_order.bind(i))
		gates.append(button)
	for f in 7:
		if f == hud.main.runtime.human_faction:
			continue
		var button := _row(ROSTER_Y + 42 + factions.size() * ROW_HEIGHT, ROW_HEIGHT)
		button.pressed.connect(_inspect.bind(f))
		factions[f] = button
		var gun := Node2D.new()
		gun.position = Vector2(17, 24)
		gun.texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		gun.rotation = -0.65
		gun.scale = Vector2.ONE * 0.60
		gun.draw.connect(_portrait.bind(gun, f))
		button.add_child(gun)
	hide()


func _row(y: float, height: float) -> Button:
	var button := Button.new()
	button.focus_mode = FOCUS_NONE
	button.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	button.position = Vector2(7, y)
	button.size.y = height - 2
	for state in ["normal", "hover", "pressed", "disabled"]:
		button.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	add_child(button)
	return button


func _order(i: int) -> void:
	if is_visible_in_tree() and gates[i].is_visible_in_tree() and not gates[i].disabled:
		var target: int = hud.main.court_trial.MARKS[i] if hud.main.bounty_active() else Court.FIRST_GATE + i
		hud.c.command(hud.main, target)


func _inspect(f: int) -> void:
	if is_visible_in_tree() and panel.field_orders.mode == panel.field_orders.Mode.CLOSED:
		panel.field_orders.inspect_gun(f)


func refresh(available: bool) -> void:
	# The formal panel may refresh once before a saved treaty is restored.
	visible = available and panel._compact and not panel._expanded and panel._command_live() \
		and hud.main.runtime.diplomacy != null and not panel.settlement.visible and not panel._faction_popup.visible
	if not visible:
		return
	var main = hud.main
	var me: int = main.runtime.human_faction
	var edge := ceilf(main._court_right_edge()) + LayoutCoordinator.COURT_RAIL_GAP
	var width := LayoutCoordinator.COURT_COLUMN_WIDTH
	if edge + width + LayoutCoordinator.COURT_SIDE > main._view_size.x:
		hide()
		return
	var available_height: float = main._view_size.y - LayoutCoordinator.COURT_COLUMN_TOP - LayoutCoordinator.COURT_BOTTOM
	var pitch := clampf((available_height - ROSTER_Y - 51) / 6.0, 43, 52)
	size = Vector2(width, ROSTER_Y + 42 + pitch * 6 + 9)
	position = Vector2(edge, LayoutCoordinator.COURT_COLUMN_TOP)
	_reserved = panel.joint_banner.reserves_notice(main.runtime.diplomacy, me, main.match_tick)
	if _gates_bg.size.x != width or _gates_bg.mode != hud.glass_mode or _roster_bg.size.y != size.y - ROSTER_Y:
		_gates_bg.fit(Rect2(0, 0, width, ROSTER_Y - 10), hud.glass_mode)
		_roster_bg.fit(Rect2(0, ROSTER_Y, width, size.y - ROSTER_Y), hud.glass_mode)
	_gates_bg.visible = not _reserved and hud.glass_mode != Glass.MATTE
	var ready: bool = hud.c.ready(main, me)
	for button in gates:
		button.visible = not _reserved
		button.size.x = width - 14
		button.disabled = not ready
		button.mouse_default_cursor_shape = CURSOR_POINTING_HAND if ready else CURSOR_ARROW
	if main.bounty_active():
		for i in 3:
			var f: int = main.court_trial.MARKS[i]
			gates[i].disabled = not ready or main.runtime.turrets[f].is_destroyed or not hud.c._possible(main.runtime, me, f)
			gates[i].mouse_default_cursor_shape = CURSOR_ARROW if gates[i].disabled else CURSOR_POINTING_HAND
			gates[i].tooltip_text = "集火%s主炮，每点伤害得 %d 金，最多 20 金。" % [GameConfig.faction_name(f), 2 if f == 0 else 1]
	var row := 0
	for f in factions:
		var button: Button = factions[f]
		button.position.y = ROSTER_Y + 42 + row * pitch
		button.size = Vector2(width - 14, pitch)
		button.get_child(0).position.y = pitch * 0.5
		row += 1
		button.disabled = not main._diplomacy_faction_alive(f)
		button.mouse_default_cursor_shape = CURSOR_ARROW if button.disabled else CURSOR_POINTING_HAND
		var gun = main.runtime.turrets[f]
		var info := "出局" if button.disabled else "查看炮塔与外交"
		if f == 0 and not button.disabled:
			info = "君主"
		button.tooltip_text = "%s · %s · %s\n主炮耐久 %d / %d" % [GameConfig.faction_name(f), main.commander_name(f), info, maxi(0, gun.health), gun.max_health]
		var portrait: Node2D = button.get_child(0)
		var state := [gun.health, gun.max_health, gun.upgrade_level]
		if portrait.get_meta("state", []) != state:
			portrait.set_meta("state", state)
			portrait.queue_redraw()
	queue_redraw()


func _portrait(canvas: Node2D, f: int) -> void:
	var gun = hud.main.runtime.turrets.get(f)
	if is_instance_valid(gun):
		var snapshot: Dictionary = gun.presentation_snapshot()
		# Static silhouettes must not freeze a hit flash or a mid-shot recoil.
		for key in ["damage_flash", "muzzle_flash", "salvo_kick", "upgrade_flash", "burst_ratio", "stockpile_ratio", "stockpile_ready_flash"]:
			snapshot[key] = 0.0
		snapshot.locked = false
		snapshot.stockpile_enabled = false
		snapshot.presentation_bound = true
		Renderer.draw(canvas, snapshot)


func _text(value: String, x: float, y: float, px: int, tint: Color, bold := false, right := false) -> void:
	var font: Font = hud.briefing.title if bold else hud.briefing.body
	var align := HORIZONTAL_ALIGNMENT_RIGHT if right else HORIZONTAL_ALIGNMENT_LEFT
	draw_string(font, Vector2(x, y), value, align, size.x - x - 12, px, tint)


func _highlight(button: Button, active: bool) -> void:
	var box := button.get_rect()
	if active:
		draw_rect(box, Color("#233b44"))
		draw_rect(Rect2(box.position, Vector2(3, box.size.y)), MINT)
	elif button.is_hovered() and not button.disabled:
		draw_rect(box, Color("#30485a") if button.button_pressed else Color("#223644"))


func _draw() -> void:
	var main = hud.main
	var me: int = main.runtime.human_faction
	var tick: int = main.match_tick
	var c = hud.c
	if not _reserved:
		if hud.glass_mode == Glass.MATTE:
			draw_style_box(_surface, Rect2(0, 0, size.x, ROSTER_Y - 10))
		_text("悬赏目标" if main.bounty_active() else "门楼争夺", 12, 30, 17, PAPER, true)
		var age: int = tick - c.times[me]
		var duration: int = c.player_duration(me)
		var label := "点选集火"
		var tint := MINT if age >= Court.RESET else QUIET
		if main.runtime.turrets[me].is_destroyed:
			label = "主炮已毁"
		elif c.pending != Court.NONE and c.diplomacy.pact.has("funded") and c.diplomacy.pact.status == Court.Envoys.AGREED and c.diplomacy.remaining(tick) > 0:
			label = "改令会失信"
			tint = ALERT
		elif c.pending != Court.NONE:
			label = "可改令"
		elif age < Court.RESET:
			var active: bool = c.focusing(main.runtime, me, tick)
			var remaining: int = (duration if active else Court.RESET) - age
			label = ("集火 %d秒" if active else "冷却 %d秒") % ceili(remaining / 60.0)
		_text(label, 88, 29, 14, tint, false, true)
		for i in 3:
			if main.bounty_active():
				var mark: int = main.court_trial.MARKS[i]
				_draw_mark(i, mark, c.pending == mark or (age < duration and c.targets[me] == mark))
			else:
				_draw_gate(i, me, c.pending == Court.FIRST_GATE + i or (age < duration and c.targets[me] == Court.FIRST_GATE + i))
	if hud.glass_mode == Glass.MATTE:
		draw_style_box(_surface, Rect2(0, ROSTER_Y, size.x, size.y - ROSTER_Y))
	_text("各方动向", 12, ROSTER_Y + 29, 17, PAPER, true)
	_text("点选交涉", 88, ROSTER_Y + 28, 14, QUIET, false, true)
	var mail: Dictionary = c.diplomacy.letter(me, me, tick)
	for f in factions:
		_draw_faction(f, me, tick, mail)


func _draw_mark(i: int, f: int, active: bool) -> void:
	var button := gates[i]
	_highlight(button, active)
	var y := button.position.y + 24
	var gold: int = hud.main.court_trial.haul[f]
	var ink := GameConfig.faction_color(f).lightened(0.4)
	var label := "王城 ×2" if f == 0 else GameConfig.faction_name(f)
	var info := "已取满" if gold == 20 else "%d/20" % gold
	if hud.main.runtime.turrets[f].is_destroyed:
		info = "已毁"
	elif hud.main.runtime.diplomacy.are_allies(2, f):
		info = "盟友"
	_text(label, 14, y, 16, ink, true)
	_text(info, 82, y, 14, MINT if gold == 20 else PAPER, false, true)
	draw_rect(Rect2(14, y + 11, size.x - 28, 4), Color("#344958"))
	draw_rect(Rect2(14, y + 11, (size.x - 28) * gold / 20, 4), ink)


func _draw_gate(i: int, me: int, active: bool) -> void:
	var button := gates[i]
	_highlight(button, active)
	var y := button.position.y + 26
	var field = hud.main.runtime.battlefield
	var start: Vector2i = MapRules.COURT_GATES[i].position
	for cell in 9:
		var offset := Vector2i(cell % 3, cell / 3)
		var f: int = field.owner_at(start + offset)
		var tint := GameConfig.faction_color(f).lightened(0.18) if f >= 0 and f < field.faction_count else Color("#465e70")
		draw_rect(Rect2(Vector2(14, y - 13) + Vector2(offset) * 10, Vector2(8, 8)), tint)
	_text(Court.GATES[i], 51, y + 6, 16, PAPER, true)
	var owner: int = hud.c.owners[i]
	var mine: int = hud.c.progress[i][me] if not hud.c.progress[i].is_empty() else 0
	var detail := "中立" if not mine else "我方 %d/5" % mine
	var tint := QUIET if not mine else MINT
	if owner >= 0:
		detail = ("我方" if owner == me else GameConfig.faction_name(owner)) + "占领"
		tint = GameConfig.faction_color(owner).lightened(0.48)
	var left: int = hud.c.retake_left(i, hud.main.match_tick)
	if left > 0:
		detail = "反攻 %d秒" % left
		tint = Color("#ffce93")
	if hud.c.pending == Court.FIRST_GATE + i:
		detail = "待发·撤销"
		tint = MINT
	_text(detail, 90, y + 6, 15, tint, false, true)


func _location(gun) -> String:
	var center: Vector2 = hud.main._court_frame(hud.main._board_transform()).get_center()
	var offset: Vector2 = gun.get_global_transform_with_canvas().origin - center
	if offset.length() < 20:
		return "中央王城"
	var sector := posmod(roundi(offset.angle() / (PI / 4)), 8)
	return ["右侧", "右下方", "下方", "左下方", "左侧", "左上方", "上方", "右上方"][sector]


func _draw_faction(f: int, me: int, tick: int, mail: Dictionary) -> void:
	var button: Button = factions[f]
	var y := button.position.y
	var c = hud.c
	var gun = hud.main.runtime.turrets[f]
	var tint := GameConfig.faction_color(f).lightened(0.4)
	var faction := GameConfig.faction_name(f)
	var clue := ""
	var ink := QUIET
	_highlight(button, false)
	if button.disabled:
		clue = "出局·" + c.visible_role(f, me, false)
		tint = QUIET
	elif gun.is_destroyed:
		clue = "主炮已毁"
	elif tick - c.times[f] < Court.DURATION and c._possible(hud.main.runtime, f, c.targets[f]):
		var threat: bool = c.targets[f] == me
		clue = "攻我方" if threat else c.clue(f)
		ink = ALERT if threat else PAPER
	elif c.diplomacy.speaking(f, tick):
		clue = "称" + c.diplomacy.statement(f)
	else:
		clue = _location(gun)
	var relation := ""
	var d = hud.main.runtime.diplomacy
	if not button.disabled:
		if d.goal(f) == me:
			relation = "围攻我方"
		elif mail.get("status") == Court.Envoys.AGREED and f in [mail.partner, mail.foe]:
			relation = "密约" if f == mail.partner else "共攻目标"
			if f == mail.partner and c.volley.launch >= 0:
				relation = "弹药就绪" if c.volley.armed(hud.main.runtime, f) else "装填中"
		elif d.are_allies(me, f):
			relation = "援军" if d.support[f] >= 0 else "盟友"
		elif d.goal(me) == f:
			relation = "合围目标"
		elif f != 0 and (c.owners.count(f) >= 2 or c.target_is_cover(f, tick) or c._intercepting(f, tick)):
			relation = c.public_read(f, tick)
		elif f != 0 and c.diplomacy.speaking(f, tick) and c.diplomacy.words[f].target == Court.Envoys.PROTECT \
				and c.targets[f] >= Court.FIRST_GATE and tick - c.times[f] < Court.DURATION:
			relation = c.public_read(f, tick)
	var named: String = faction + " " + ("君主" if f == 0 else hud.main.commander_name(f))
	var available := size.x - 44 - 12 - 5 - maxf(clue.length() * 14.0, relation.length() * 14.0)
	var name_width: float = hud.briefing.title.get_string_size(named, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
	if name_width <= available:
		faction = named
	else:
		name_width = hud.briefing.title.get_string_size(faction, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
	var hurt: bool = not button.disabled and gun.health < gun.max_health
	_text(faction, 44, y + (25 if hurt else 29), 15, tint, true)
	if not relation.is_empty():
		var alert := relation.ends_with("目标") or relation.contains("却") or relation in ["手握两门", "围攻我方"]
		_text(relation, 84, y + 40, 14, ALERT if alert else MINT, false, true)
	_text(clue, 84, y + (19 if relation else 28), 14, ink, false, true)
	if not hurt and not button.is_hovered():
		return
	var bar := Rect2(44, y + 35, name_width, 3)
	draw_rect(bar, Color("#31404d"))
	bar.size.x *= clampf(float(gun.health) / maxi(1, gun.max_health), 0, 1)
	draw_rect(bar, tint.darkened(0.15))


func draw_locator(canvas: Control, xf: Transform2D) -> void:
	if not is_visible_in_tree():
		return
	var rt = hud.main.runtime
	for i in 3:
		if gates[i].visible and gates[i].is_hovered():
			if hud.main.bounty_active():
				var mark: int = hud.main.court_trial.MARKS[i]
				_locate_gun(canvas, rt.turrets[mark], mark)
				return
			var cell := Rect2(MapRules.COURT_GATES[i]).get_center()
			_brackets(canvas, xf * (cell * rt.battlefield.cell_size), MINT)
			return
	for f in factions:
		var button: Button = factions[f]
		if button.is_hovered() and not button.disabled:
			var gun = rt.turrets[f]
			if gun.is_destroyed:
				gun = rt.turret_roster.next_live_turret(f)
			_locate_gun(canvas, gun, f)
			return
	if hud.keep_hint.visible:
		_brackets(canvas, hud.keep_point, hud.GOLD, 28)


func _locate_gun(canvas: Control, gun, f: int) -> void:
	if is_instance_valid(gun) and not gun.is_destroyed:
		var point: Vector2 = canvas.get_global_transform_with_canvas().affine_inverse() * gun.get_global_transform_with_canvas().origin
		_brackets(canvas, point, GameConfig.faction_color(f).lightened(0.65))


func _brackets(canvas: Control, center: Vector2, tint: Color, radius := 24) -> void:
	for dir in [Vector2(-1,-1), Vector2(-1,1), Vector2(1,-1), Vector2(1,1)]:
		var corner: Vector2 = center.round() + dir * radius
		var line := PackedVector2Array([corner - Vector2(8 * dir.x, 0), corner, corner - Vector2(0, 8 * dir.y)])
		canvas.draw_polyline(line, Color("#0e1b28"), 4)
		canvas.draw_polyline(line, tint, 2)
