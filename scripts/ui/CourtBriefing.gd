extends Control

# Only the observing player's private role is passed to this readout.
const Court = preload("res://scripts/RoyalCourt.gd")
const ART = preload("res://assets/ui/court_seals.png")
const ROLES := [Court.LORD, Court.GUARD, Court.REBEL, Court.CLAIMANT]
const PAPER := Color("#f0f4f7")
const QUIET := Color("#b1c5d4")
const ATTACK_KEEP := ["点中央王城", "选「我方集火」"]
const MINT := Color("#92e2ce")
const RULE := Color("#455968")
var body := preload("res://assets/ui/fonts/Body.tres")
var title := preload("res://assets/ui/fonts/Strong.tres")
var _state := []
var _icons := []
var _panels := {}
var _tabs := {}
var _back := StyleBoxFlat.new()
var _main
var _me := -1
var _column := false
var _receipt := ""
var _receipt_until := -1
var _deposited := 0
var _shot_at := -100


func bind(main) -> void:
	_main = main
	_me = main.runtime.human_faction
	var local = main.runtime.chambers[_me]
	local.peg_contact.connect(_on_peg)
	local.gate_hit.connect(_on_gate)
	local.gate_multiplier_applied.connect(_on_multiplier)
	main.presentation_events.released.connect(_on_deposit)
	if main.runtime.fire_system != null:
		main.runtime.fire_system.flood_shot.connect(_on_shot)
	var gun = main.runtime.turret_roster.entity(_me + 1)
	if is_instance_valid(gun):
		gun.shot.connect(_on_shot)


func _on_peg(_id: int, _point: Vector2) -> void:
	if _column and is_visible_in_tree() and is_instance_valid(_main.audio_manager):
		_main.audio_manager.play("peg")


func _on_gate(_id: int, kind: String, _pending: int, award: int, _ball: int) -> void:
	if award > 0:
		_deposited = 0
		_receipt = ("建材 +%d" if kind == "materials" else "储备 +%d") % award
		_receipt_until = _main.match_tick + MatchClock.TICKS_PER_SECOND


func _on_multiplier(_id: int, factor: int, pending: int) -> void:
	_deposited = 0
	_receipt = "×%d  待发 %d" % [factor, pending]
	_receipt_until = _main.match_tick + MatchClock.TICKS_PER_SECOND


func _on_deposit(id: int, accepted: int) -> void:
	if id == _me and accepted > 0:
		_deposited = accepted
		_receipt = "火力入库 +%d" % accepted
		_receipt_until = _main.match_tick + MatchClock.TICKS_PER_SECOND


func _on_shot(gun, _origin: Vector2, _heading: Vector2, _weight: int, _wave: int) -> void:
	if gun == _main.runtime.turret_roster.entity(_me + 1):
		_shot_at = _main.match_tick


func _init() -> void:
	name = "CourtBriefing"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_back.bg_color = Color("#101d28", 0.96)
	_back.set_corner_radius_all(8)
	_back.corner_radius_top_left = 0
	_back.corner_radius_bottom_left = 0
	for i in 9:
		var icon := AtlasTexture.new()
		icon.atlas = ART
		icon.region = Rect2(i % 3 * 128, i / 3 * 128, 128, 128)
		icon.filter_clip = true
		_icons.append(icon)


func _button(button: Button, index: int, enabled: bool) -> void:
	button.icon = _icons[index] if enabled else null
	if enabled:
		button.add_theme_constant_override("icon_max_width", 16)
		button.add_theme_constant_override("h_separation", 4)
		button.add_theme_color_override("icon_pressed_color", Color("#14222d"))
		button.add_theme_color_override("icon_hover_pressed_color", Color("#14222d"))
	else:
		button.remove_theme_constant_override("icon_max_width")
		button.remove_theme_constant_override("h_separation")
		button.remove_theme_color_override("icon_pressed_color")
		button.remove_theme_color_override("icon_hover_pressed_color")


# Only switch themes on entry or F7. The regular HUD owns input and layout.
func set_study(enabled: bool, hud) -> void:
	var panel = hud.get_parent()
	var theme_override := Theme.new()
	theme_override.default_font = body
	for node in [panel._command_panel, panel._quick_bar, hud.clues, hud.book]:
		node.theme = theme_override if enabled else null
	for node in [panel._command_panel, panel._quick_bar]:
		if enabled:
			var current: StyleBoxFlat = node.get_theme_stylebox("panel")
			_panels[node] = current
			var surface := current.duplicate() as StyleBoxFlat
			surface.bg_color = Color("#101e29")
			surface.border_color = Color("#435665")
			surface.border_width_top = 1
			if node == panel._command_panel:
				surface.content_margin_left = 6
				surface.content_margin_right = 6
			surface.set_corner_radius_all(10)
			node.add_theme_stylebox_override("panel", surface)
		elif _panels.has(node):
			node.add_theme_stylebox_override("panel", _panels[node])
			_panels.erase(node)
	for tab in panel._tab_buttons.values():
		if enabled:
			var original: StyleBoxFlat = tab.get_theme_stylebox("pressed")
			_tabs[tab] = original
			var pressed := original.duplicate() as StyleBoxFlat
			pressed.bg_color = Color("#ace1d6")
			pressed.border_color = Color("#c4ede5")
			tab.add_theme_stylebox_override("pressed", pressed)
			tab.add_theme_stylebox_override("hover_pressed", pressed)
			tab.add_theme_color_override("font_hover_pressed_color", Color("#14222d"))
		else:
			tab.add_theme_stylebox_override("pressed", _tabs[tab])
			tab.add_theme_stylebox_override("hover_pressed", _tabs[tab])
			tab.remove_theme_color_override("font_hover_pressed_color")
			_tabs.erase(tab)
	for group in [panel._direction_buttons, panel._quick_direction_buttons]:
		for i in group.size():
			_button(group[i], 4 + i, enabled)
	_button(hud.clues, 7, enabled)
	for button in panel._action_buttons.values():
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if enabled else TextServer.AUTOWRAP_OFF
	for value in panel._resource_labels.values():
		if enabled:
			value.add_theme_font_override("font", title)
		else:
			value.remove_theme_font_override("font")
	for ch in hud.main.runtime.chambers.values():
		ch.set_court_font(title if enabled else null, panel._command_live() and ch.faction_id != _me)
	panel.set_court_preview(enabled)
	panel._court_dock.activate(panel, enabled)


func update_info(hud, width: float, role: String, gates: int, mission: String, status: String) -> void:
	_column = false
	var news := []
	if hud.public_line.visible:
		news.append([hud.public_line.text, Color("#a4c9ea")])
	news.append([hud.pledge.text, QUIET])
	if hud.private_line.visible:
		news.append([hud.private_line.text, MINT])
	var next := [role, gates, mission, status, news]
	if _state == next and is_equal_approx(size.x, width):
		return
	_state = next
	size = Vector2(width, (104 if news.size() == 3 else 116) + news.size() * _news_height(news.size()))
	queue_redraw()


func _news_height(count: int) -> int:
	return 43 if count == 3 else 59


func _line(text: String, x: float, baseline: float, point: int, color: Color, strong := false, end := 0.0) -> void:
	var face: Font = title if strong else body
	var available := size.x - x - end
	while point > 12 and face.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, point).x > available:
		point -= 1
	draw_string(face, Vector2(x, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, available, point, color)


func _draw() -> void:
	if _state.is_empty():
		return
	if _column:
		_draw_column()
		return
	draw_style_box(_back, Rect2(-10, -13, size.x + 16, size.y + 60))
	var role: String = _state[0]
	var news: Array = _state[4]
	var narrow := size.x < 145
	var y := 0.0
	for message in news:
		var lines: PackedStringArray = message[0].split("\n", true, 1)
		_line(lines[0], 0, y + 16, 15 if narrow else 16, message[1])
		_line(lines[1], 0, y + (35 if news.size() == 3 else 39), 15 if narrow else 16, QUIET if message[1] == QUIET else PAPER)
		y += _news_height(news.size())
	draw_line(Vector2(0, y), Vector2(size.x, y), RULE, 1)
	var index := ROLES.find(role)
	if index >= 0:
		draw_texture_rect(_icons[index], Rect2(0, y + 14, 25, 25), false)
	_line(role, 31, y + 34, 20 if narrow else 22, PAPER, true, 38)
	_line("%d 门" % _state[1], size.x - 34, y + 33, 15, QUIET)
	_line(_state[2], 0, y + 65, 17 if narrow else 18, PAPER, true)
	_line(_state[3], 0, y + 92, 15 if narrow else 16, MINT)


# Only public eliminations count toward the loyalists' objective.
func _objective(hud, role: String) -> Array:
	if _main.court_trial != null:
		var run = _main.court_trial
		if _main.bounty_active():
			return ["赏金 %d / 32" % run.total(), minf(1, run.total() / 32.0)]
		return ["坚守 %.1f / 20 秒" % (floorf(run.held/6.0)/10.0),float(run.held)/run.GOAL]
	if role == Court.CLAIMANT:
		var held: int = hud.c.owners.count(_me)
		return ["已占 %d 门" % held, minf(1.0, held / 2.0)]
	if role == Court.REBEL:
		var keep = _main.runtime.turret_roster.entity(1)
		var hp: int = maxi(0, keep.health) if is_instance_valid(keep) else 0
		var cap: int = maxi(1, keep.max_health) if is_instance_valid(keep) else 1
		return ["王城耐久 %d/%d" % [hp, cap], float(hp) / cap]
	var fallen := 0
	for f in range(1, 7):
		if not _main._diplomacy_faction_alive(f) and hud.c.visible_role(f, _me, false) == Court.REBEL:
			fallen += 1
	return ["叛军出局 %d/3" % fallen, fallen / 3.0]


# Use the player's own mission and public orders only. A siege is evidence,
# not proof of identity. Never suggest firing at an ally.
func _next_move(c, me: int, tick: int) -> Array:
	if _main.court_trial != null:
		return ["同时守住两门","失守重新计时"] if c.owners.count(me)>=2 else ["点门楼抢占地格","九格占五格夺门"]
	var rt = _main.runtime
	# On continue the HUD is created before the diplomacy state is restored.
	if rt.diplomacy == null or not _main._diplomacy_faction_alive(me):
		return []
	if c.pending != Court.NONE:
		return ["已选目标", "炮塔装填后开火"]
	var role: String = c.roles[me]
	if role == Court.CLAIMANT:
		var held: int = c.owners.count(me)
		if held >= 2:
			return ["守住两座门楼", "活到破城就独胜"]
		return ["点门楼抢占地格" if held == 0 else "再夺一座门楼", "九格占五格夺门"]
	if role == Court.REBEL:
		for holder in c.owners:
			if holder > 0 and holder != me and c.owners.count(holder) >= 2:
				return ["先抢对方一座门", "防野心家夺胜"]
		if not c._possible(rt, me, 0):
			return ["暂时不能攻城", "留意两门归属"]
		if c._attacking(me, 0, tick):
			return ["先破墙再打主炮", "找人一起攻城"]
		return ATTACK_KEEP
	for side in range(1, 7):
		if c._attacking(side, 0, tick) and c._possible(rt, me, side):
			return [GameConfig.faction_name(side) + "正在攻城", "点其主炮拦截"]
	return ["先看谁在攻城", "点敌炮选集火"]


func update_column(hud, extent: Vector2, me: int, status: String) -> void:
	var rt = _main.runtime
	var tick: int = _main.match_tick
	var role: String = hud.c.roles[me]
	var ch = rt.chambers[me]
	var notice: String = _receipt if tick < _receipt_until else "待发 %d" % ch.pending_count
	if tick >= _receipt_until:
		notice = ["待发%d · 右门装弹" % ch.pending_count, "左门得储备", "左门得建材"][rt.development.mode(me)]
	if ch.is_damaged:
		notice = "仓室损坏"
	elif ch.jammed_time_left > 0:
		notice = "仓室短路"
	elif tick < _receipt_until and _deposited > 0 and _shot_at >= _receipt_until - MatchClock.TICKS_PER_SECOND:
		notice = "入库 %d · 开火" % _deposited
	elif tick >= _receipt_until and tick - _shot_at < 24:
		notice = "上一发已出膛"
	var news := []
	if hud.private_line.visible:
		news.append([hud.private_line.text, MINT])
	if hud.c.diplomacy.speaking(me, tick):
		news.append([hud.pledge.text, Color("#ffc590")])
	if hud.public_line.visible:
		news.append([hud.public_line.text, Color("#a4c9ea")])
	var pulse := 0
	var hint: String = hud.c.card_hint(rt, tick) if hud.c.card >= 0 else ""
	if hud.join.visible or hud.load_round.visible:
		var pact: Dictionary = hud.c.diplomacy.pact
		var focus := "%s → %s" % [GameConfig.faction_name(pact.partner), GameConfig.faction_name(pact.foe)]
		news = [[focus + "\n" + status, MINT]]
	elif hud.c.card in Court.Cards.TRIAL and news.size() < 2 and not news.is_empty():
		news.push_front([Court.Cards.CARDS[hud.c.card][0] + "\n" + hint, MINT])
	if _main.battle_fx_enabled and not hud.ArtStyle.low_effect():
		pulse = clampi(12 - (tick - _shot_at), 0, 12)
	var letters: bool = hud.c.offers.left(tick) > 0
	var coach := _next_move(hud.c, me, tick) if _main.first_siege == null and not letters and news.is_empty() and hud.c.card < 0 else []
	var orders = hud.get_parent().field_orders
	if _main.first_siege == null and _main.court_trial == null and (orders.card.visible or orders.hint.visible):
		# A map prompt is stale as soon as the player starts inspecting a gun.
		var guide_keep: bool = coach == ATTACK_KEEP and orders.can_order_keep() and status == "点门楼或敌炮"
		coach = []
		if guide_keep:
			status = "王城已选 · 未下令"
			coach = ["点「我方集火」", "开火后持续 10 秒"]
		elif status == "点门楼或敌炮" and news.is_empty():
			status = "选择行动" if orders.card.visible else "选择炮塔"
	if _main.first_siege != null and status == "点门楼或敌炮":
		status = "教学 · 跟随亮框"
	var mission: String = "双门坚守" if _main.court_trial != null else hud.c.mission(me)
	if _main.bounty_active():
		mission = "赏金撤离"
		news.clear()
		coach = _main.court_trial.advice()
	var next := [role, rt.development.mode(me), mission, status, news, _objective(hud, role),
		_main.get_faction_fire_inventory(me), notice, pulse, tick < _receipt_until, hud.c.card, hud.c.spent, hint, letters, coach,
		hud.join.visible or hud.load_round.visible]
	if _column and _state == next and size == extent:
		return
	_column = true
	_state = next
	size = extent
	queue_redraw()


func highlights_keep() -> bool:
	return _column and visible and not _state[15] and _state[3] == "点门楼或敌炮" and _state[14] == ATTACK_KEEP


func _draw_column() -> void:
	var narrow := size.x < 160
	var role: String = _state[0]
	var messages: Array = _state[4]
	var ink := GameConfig.faction_color(_me).lightened(0.44)
	var pad := 11.0 if narrow else 16.0
	var span := size.x - 2 * pad
	var badge := 26.0 if narrow else 34.0
	draw_texture_rect(_icons[ROLES.find(role)], Rect2(pad, 32 - badge / 2, badge, badge), false)
	var header_x := pad + badge + (5 if narrow else 9)
	_line(role, header_x, 31, 21 if narrow else 23, PAPER, true, 45)
	_line("我方 · " + GameConfig.faction_name(_me), header_x, 51, 15, ink, true, 10)

	# The cabinet fills y=66..293. The command bar already carries production
	# mode and ammunition, so reserve one line here for the chamber itself.
	var flash: float = _state[8] / 12.0
	if flash > 0:
		draw_rect(Rect2(pad, 301, span, 28), Color("#ff9b57", 0.19 * flash))
	var receipt: String = _state[7]
	var pt := 15 if narrow else 16
	var offset := maxf(pad, floorf((size.x - title.get_string_size(receipt, HORIZONTAL_ALIGNMENT_LEFT, -1, pt).x) / 2))
	_line(receipt, offset, 321, pt, Color("#ffbe85") if _state[9] else ink, true, pad)
	draw_line(Vector2(pad, 338), Vector2(size.x - pad, 338), RULE, 1)
	_line(_state[2], pad, 366, 17 if narrow else 19, PAPER, true, pad)
	_line(_state[5][0], pad, 390, 15, QUIET, false, pad)
	draw_rect(Rect2(pad, 399, span, 4), RULE)
	var progress: float = _state[5][1]
	if progress > 0:
		draw_rect(Rect2(pad, 399, span * progress, 4), Color("#ff9878") if role == Court.REBEL else ink)
	if _state[13]:
		return # The action area now belongs to the two letters.
	var coach: Array = _state[14]
	var status: String = _state[3]
	if not coach.is_empty() and status == "点门楼或敌炮":
		status = "下一步"
	if not _state[15] and (status != "点门楼或敌炮" or messages.is_empty()):
		_line(status, pad, 432, 15, MINT, true, pad)
	if messages.is_empty() and _state[10] >= 0:
		var info: Array = Court.Cards.CARDS[_state[10]]
		_line(("已用 " if _state[11] else "锦囊 ") + info[0], pad, 467, 16, PAPER, true, pad)
		_line(_state[12], pad, 491, 15, QUIET, false, pad)
	elif not coach.is_empty():
		var top := minf(464, size.y - 83) if _main.bounty_active() else 464.0
		_line(coach[0], pad, top, 16, PAPER, true, pad)
		_line(coach[1], pad, top + 24, 15, QUIET, false, pad)
	# Keep the private deal and own promise ahead of a public declaration.
	# Opponent orders are also visible in the roster and clues.
	var y := minf(442, size.y - 136) if messages.size() > 1 else 454.0
	if _state[15]:
		y = 430
	for message in messages:
		var lines: PackedStringArray = message[0].split("\n", true, 1)
		if y + 35 > size.y - 57:
			break
		_line(lines[0], pad, y + 14, 15, message[1], false, pad)
		if lines.size() == 2:
			_line(lines[1], pad, y + 35, 15, PAPER, false, pad)
		y += 43
