extends Control

# Screen-space interaction only. Main owns the quote, transfer and AI response.
const Court = preload("res://scripts/RoyalCourt.gd")
var court_fire := Button.new()
var court_actions := HBoxContainer.new()
var protect := Button.new()
var denounce := Button.new()
var whisper := Button.new()
const Orders = preload("res://scripts/FieldOrders.gd")
const UI = preload("res://scripts/ui/NeutralTheme.gd")
const Campaign = preload("res://scripts/AllianceCampaign.gd")
const GOLD := Color("#ffda8c")
const FOE := Color("#ff967d")
const FRIEND := Color("#89ecd0")
const INK := Color("#091522")
enum Mode { CLOSED, INTEL, PICK_ALLY, PICK_FOE, PICK_SECRET, QUOTE, RECEIPT, OWN, FRONT, BARGAIN }
var terms_shown := {}
var counter_letter := Button.new()
var share_letter := Button.new()
var decline_letter := Button.new()
var dismiss := Button.new()

var panel
var main
var mode := Mode.CLOSED
var focus_id := -1
var ally := -1
var foe := -1
var tier := 1
var hover := -1
var selected_gun
var hover_gun
var candidates: Array[int] = []
var tags := {}
var cells: Array = []
var pressed_cells: Array = []
var message := ""
var card := PanelContainer.new()
const Glass = preload("res://scripts/ui/CourtGlass.gd")
var _surface := Glass.MATTE
var _plate: Glass
var title := Label.new()
var stats := Label.new()
var warning := Label.new()
var note := Label.new()
var actions := HBoxContainer.new()
var controls := HBoxContainer.new()
var policy := Button.new()
var upgrade := Button.new()
var gather := Button.new()
var request := Button.new()
var supply := Button.new()
var raid := Button.new()
var credit := Label.new()
var discuss := Button.new()
var amendments := VBoxContainer.new()
var treaty_buttons := {}
var negotiating := false
var treaty_start := -1
var intent := ""
var armed := false
var hold_start := -1
const HOLD_MS := 650
var attack := Button.new()
var target_cell := Vector2i(-1, -1)
var showing_sector := false
var truce := Button.new()
var enlist := Button.new()
var revise := Button.new()
var retarget := Button.new()
var declined_count := 0
var surround := Button.new()
var prices := HBoxContainer.new()
var send := Button.new()
var hint := PanelContainer.new()
var instruction := Label.new()


func set_surface(mode: int) -> void:
	_surface = mode
	if not card.is_inside_tree():
		return
	# The card keeps its 12 px text inset, independent of the 18 px texture slices.
	var frame := UI.panel_style(true, 10, 12)
	if mode != Glass.MATTE:
		frame.border_color = Color.TRANSPARENT
		frame.bg_color = Color("#08121eea")
		if _plate == null:
			var mount := Control.new()
			mount.mouse_filter = Control.MOUSE_FILTER_IGNORE
			card.add_child(mount)
			card.move_child(mount, 0)
			_plate = Glass.new()
			mount.add_child(_plate)
			card.resized.connect(_fit_plate)
	card.add_theme_stylebox_override("panel", frame)
	_fit_plate()


func _fit_plate() -> void:
	if _plate != null:
		_plate.fit(Rect2(Vector2(-12, -12), card.size), _surface)


func setup(command_panel) -> void:
	panel = command_panel
	main = panel._main
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	UI.apply_panel(card, true, 10, 12)
	card.custom_minimum_size.x = 276
	card.minimum_size_changed.connect(_fit_visible_card)
	add_child(card)
	if _surface != Glass.MATTE:
		set_surface(_surface)
	var box := VBoxContainer.new()
	card.add_child(box)
	box.add_theme_constant_override("separation", 6)
	var header := HBoxContainer.new()
	box.add_child(header)
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	UI.apply_label(title, 19)
	header.add_child(title)
	_button(header, dismiss, "关闭", close)
	dismiss.size_flags_horizontal = SIZE_SHRINK_END
	for line in [stats, warning, note]:
		UI.apply_label(line, 15, UI.TEXT)
		box.add_child(line)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_color_override("font_color", GOLD)
	UI.apply_label(credit, 14, FRIEND)
	box.add_child(credit)
	_button(box, discuss, "协商盟约", _discuss)
	box.add_child(amendments)
	for kind in ["mutual", "renew", "peace"]:
		var btn := Button.new()
		_button(amendments, btn, "", _amend.bind(kind))
		treaty_buttons[kind] = btn
	box.add_child(actions)
	_button(actions, truce, "谈停火", _quote_truce)
	_button(actions, enlist, "邀他参战", _pick.bind(false))
	_button(actions, surround, "围攻他", _pick.bind(true))
	enlist.tooltip_text = "与这方结盟，再选共同目标。"
	surround.tooltip_text = "把这方定为目标，再邀请邻国一起打。"
	_button(box, court_fire, "集火主炮", _court_attack)
	court_fire.hide()
	box.add_child(court_actions)
	court_actions.hide()
	_button(court_actions, protect, "护驾", _declare.bind(true))
	_button(court_actions, denounce, "讨伐", _declare.bind(false))
	_button(court_actions, whisper, "密约", _secret)
	protect.tooltip_text = "公开承诺护驾。集火命中攻城者可取信，反攻君主会失信。"
	denounce.tooltip_text = "公开号召讨伐此方，不自动开炮。32 秒内集火命中可取信。"
	whisper.tooltip_text = "选共同目标，谈妥后共攻 32 秒。密约不保停火，结盟才会停火。"
	whisper.add_theme_color_override("font_color", FRIEND)
	_button(box, policy, "", toggle_policy)
	policy.add_theme_color_override("font_color", GOLD)
	box.add_child(controls)
	_button(controls, upgrade, "", _upgrade)
	_button(controls, gather, "收集建材", _gather)
	_button(controls, request, "求援  +8 火力", _request)
	_button(controls, supply, "增援  −8 储备", _supply)
	_button(box, raid, "准备突袭", _raid)
	raid.add_theme_color_override("font_color", FOE)
	raid.button_down.connect(func(): hold_start = Time.get_ticks_msec() if armed else -1)
	_button(controls, attack, "下令进攻", _attack)
	box.add_child(prices)
	for i in 3:
		var btn := Button.new()
		_button(prices, btn, "", _price.bind(i))
		btn.toggle_mode = true
	_button(box, send, "", _send)
	_button(box, share_letter, "", _send.bind(true))
	share_letter.hide()
	_button(box, counter_letter, "", _counter_letter)
	counter_letter.hide()
	_button(box, decline_letter, "婉拒来信", _decline_letter)
	decline_letter.hide()
	var replies := HBoxContainer.new()
	box.add_child(replies)
	_button(replies, revise, "调整报价", _revise)
	_button(replies, retarget, "换合围目标", _retarget)
	send.button_down.connect(func(): pressed_cells = cells.duplicate())
	send.custom_minimum_size.y = 36
	for action in [send, upgrade, request, attack]:
		UI.apply_button(action, 16, true)
	for state in ["normal", "hover", "pressed"]:
		var box_style := UI.card_style(GOLD)
		box_style.bg_color = {"normal": Color("#ddb872"), "hover": GOLD, "pressed": Color("#c39250")}[state]
		for action in [send, upgrade, request, attack]:
			action.add_theme_stylebox_override(state, box_style)
			action.add_theme_color_override("font_color" if state == "normal" else "font_" + state + "_color", INK)
	UI.apply_panel(hint, true, 9, 7)
	const ActionSkin = preload("res://scripts/ui/CommandSkin.gd")
	if ActionSkin.enabled() and main.runtime.contest is Court:
		ActionSkin.reveal(card, box)
		ActionSkin.reveal(panel._command_panel)
		ActionSkin.dress(send, ActionSkin.Kind.PRIMARY)
		ActionSkin.dress(court_fire, ActionSkin.Kind.PRIMARY, ActionSkin.Mark.AIM)
		for reply in [share_letter, counter_letter, decline_letter]:
			ActionSkin.dress(reply)
	add_child(hint)
	var row := HBoxContainer.new()
	hint.add_child(row)
	UI.apply_label(instruction, 14, GOLD)
	row.add_child(instruction)
	_button(row, Button.new(), "取消", close)
	close()
	var settings = main._hud_ref("settings_panel")
	if is_instance_valid(settings):
		settings.visibility_changed.connect(_settings_visibility.bind(settings))
		_settings_visibility(settings)


func _settings_visibility(settings: Control) -> void:
	# Keep live terms updating, but never expose a partial Accept/Decline row.
	if not is_instance_valid(main) or not main._court_dock_active():
		show()
		return
	if visible == (not settings.visible):
		return
	visible = not settings.visible
	if not visible and armed:
		close()
	elif visible and mode != Mode.CLOSED:
		refresh()


func _button(parent: Control, b: Button, text: String, action: Callable) -> void:
	b.text = text
	b.focus_mode = FOCUS_NONE
	b.size_flags_horizontal = SIZE_EXPAND_FILL
	b.custom_minimum_size.y = 35
	panel._console_button(b, 15)
	b.pressed.connect(action)
	parent.add_child(b)


func _disarm() -> void:
	if armed and is_instance_valid(main) and main.runtime != null and main.runtime.diplomacy != null:
		main.runtime.diplomacy.clear_preparation()
	armed = false
	hold_start = -1


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and armed:
		close()


func _exit_tree() -> void:
	_disarm()


func close() -> void:
	_disarm()
	terms_shown = {}
	mode = Mode.CLOSED
	declined_count = 0
	negotiating = false
	intent = ""
	treaty_start = -1
	selected_gun = null
	hover_gun = null
	hover = -1
	focus_id = -1
	ally = -1
	foe = -1
	tier = 1
	cells = []
	pressed_cells = []
	message = ""
	candidates.clear()
	tags.clear()
	card.hide()
	hint.hide()
	queue_redraw()


func _available() -> bool:
	return is_instance_valid(main) and main.runtime != null and main.runtime.diplomacy != null \
		and main._player_command_panel == panel and panel._command_live() and not main.is_game_over \
		and not main.is_simulation_frozen() and main._construction_faction < 0 and main._local_gravity_target_faction < 0


func _alive(id: int) -> bool:
	return id >= 0 and main._diplomacy_faction_alive(id)


func _positions() -> Dictionary:
	var points := {}
	var rt = main.runtime
	var guns: Dictionary = rt.combat_turrets if not rt.combat_turrets.is_empty() else rt.turrets
	for gun in guns.values():
		if is_instance_valid(gun) and not gun.is_destroyed:
			points[gun] = gun.get_global_transform_with_canvas().origin
	return points


func _hit(pos: Vector2, touch := false) -> int:
	if mode in [Mode.PICK_ALLY, Mode.PICK_FOE, Mode.PICK_SECRET]:
		for id in tags:
			if candidates.has(id) and tags[id].has_point(pos):
				hover_gun = null
				return id
	var nearest := 35.0 if touch else 26.0
	var id := -1
	hover_gun = null
	var points := _positions()
	for gun in points:
		var distance := pos.distance_to(points[gun])
		if distance < nearest:
			nearest = distance
			id = gun.faction_id
			hover_gun = gun
	return id if id < main.runtime.faction_count else -1


func _anchors() -> Dictionary:
	var out := {}
	var points := _positions()
	for gun in points:
		var id: int = gun.faction_id
		if not out.has(id) or gun == main.runtime.turrets.get(id):
			out[id] = points[gun]
	if points.has(selected_gun) and selected_gun.faction_id == focus_id:
		out[focus_id] = points[selected_gun]
	if hover >= 0 and points.has(hover_gun) and hover_gun.faction_id == hover:
		out[hover] = points[hover_gun]
	return out


func can_order_keep() -> bool:
	return mode == Mode.INTEL and focus_id == 0 and court_fire.is_visible_in_tree() \
			and not court_fire.disabled and main.runtime.contest is Court and main.runtime.contest.pending == Court.NONE \
			and not main.runtime.turrets[0].is_destroyed


func dock_hint() -> String:
	if mode == Mode.CLOSED or not is_visible_in_tree():
		return ""
	if hint.visible:
		return "按亮圈选择炮塔" if not candidates.is_empty() else "暂无可选炮塔"
	if not card.visible:
		return ""
	match mode:
		Mode.INTEL:
			if can_order_keep():
				return "在情报面板下令"
			return "在情报面板选择行动"
		Mode.QUOTE:
			return "核对条件后再确认" if not send.disabled else "当前无法提议"
		Mode.RECEIPT:
			return "查看提议结果"
		Mode.BARGAIN:
			return "查看协商条件"
	return ""


func handle(event: InputEvent) -> bool:
	if not visible:
		return false
	if not _available():
		if mode != Mode.CLOSED or hover >= 0:
			close()
		return false
	if event is InputEventMouseMotion:
		var previous = hover_gun
		var id := _hit(event.position)
		if id != hover or hover_gun != previous:
			hover = id
			queue_redraw()
		return false
	if mode != Mode.CLOSED and ((event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE) \
			or (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT)):
		close()
		return true
	if not ((event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT) or event is InputEventScreenTouch) \
			or not event.pressed or event.device == InputEvent.DEVICE_ID_EMULATION:
		return false
	if event is InputEventScreenTouch and (event.index != 0 or event.canceled):
		return false
	var id := _hit(event.position, event is InputEventScreenTouch)
	if mode == Mode.CLOSED and main.runtime.contest is Court:
		var ground: Vector2i = main._construction_cell_at(event.position)
		var gate := Court.gate_at(ground, 1)
		if gate >= 0:
			main.runtime.contest.command(main, Court.FIRST_GATE + gate)
			return true
		if id < 0 and main.runtime.contest.direct_rush(main, ground):
			return true
	if id < 0:
		# The cabinet gate marked 发射 is a readout, not a second fire button.
		if can_order_keep():
			var own: Rect2 = main.runtime.current_layout.get("court_cabinets", {}).get(panel._ff(), Rect2())
			if own.has_point(event.position):
				return true
		if mode in [Mode.CLOSED, Mode.FRONT]:
			var field = main.runtime.battlefield
			var cell := Orders.border_at(main, panel._ff(), main._construction_cell_at(event.position))
			if cell.x >= 0 and _alive(field.owner_at(cell)):
				panel.close_faction_popup()
				if panel._compact and panel._expanded:
					panel._on_expand_pressed()
				close()
				focus_id = field.owner_at(cell)
				target_cell = cell
				mode = Mode.FRONT
				refresh()
				return true
			if mode == Mode.CLOSED:
				return false
		close()
		return true
	var clicked = hover_gun
	if mode in [Mode.PICK_ALLY, Mode.PICK_FOE, Mode.PICK_SECRET]:
		refresh()
		if candidates.has(id):
			if mode == Mode.PICK_SECRET:
				if main.runtime.contest.ai_level == Court.STRATEGIC:
					_review_letter(id)
				elif main.runtime.contest.invite(main, ally, id):
					close()
				return true
			if mode == Mode.PICK_ALLY:
				ally = id
			else:
				foe = id
			mode = Mode.QUOTE
			focus_id = id
			selected_gun = clicked
			hover = -1
			refresh()
		return true
	inspect_gun(id, clicked)
	return true


func inspect_gun(id: int, clicked = null) -> void:
	if not _available() or not _alive(id):
		return
	close()
	panel.close_faction_popup()
	if panel._compact and panel._expanded:
		panel._on_expand_pressed()
	mode = Mode.OWN if id == panel._ff() else Mode.INTEL
	focus_id = id
	selected_gun = clicked if clicked != null else main.runtime.turrets.get(id)
	refresh()


func toggle_policy() -> void:
	if not _available() or mode != Mode.OWN or not _alive(focus_id) or focus_id != panel._ff():
		return
	var actor := int(FactionAIState.Controller.HUMAN)
	if main.set_fire_policy(focus_id, actor, not main.is_faction_stockpiling(focus_id)):
		close()
		panel._refresh()


func _own_card(me: int) -> void:
	var gun = selected_gun
	if not is_instance_valid(gun) or gun.is_destroyed or gun.faction_id != me:
		close()
		return
	var dev: DevelopmentState = main.runtime.development
	var level: int = gun.upgrade_level
	var materials := dev.material_balance(me)
	var cost := GameConfig.get_turret_upgrade_cost(level)
	var kind := "主炮" if gun == main.runtime.turrets.get(me) else ("设施炮" if gun.facility else "副炮")
	title.text = "我方%s   Lv.%d" % [kind, level + 1]
	title.add_theme_color_override("font_color", GOLD)
	stats.text = "耐久 %d/%d    建材 %d    火力 %d" % [gun.health, gun.max_health, materials, main.get_faction_fire_inventory(me)]
	var floor_shots: int = main.get_faction_reserve_target(me)
	policy.text = "全军蓄火  ·  暂缓抢地" if floor_shots == 0 else "恢复开火  ·  解除 %d 发保留" % floor_shots
	policy.tooltip_text = "全军保留 %d 发，超过部分正常开火。可随时提前恢复，合围时可等攻城锁定再放。" % (floor_shots if floor_shots > 0 else GameConfig.FIRE_RESERVE_TARGET_DEFAULT)
	var speed := 1.0 / GameConfig.get_turret_upgrade_interval_factor(level)
	warning.add_theme_color_override("font_color", UI.TEXT)
	warning.text = "射速倍率  ×%.1f" % speed
	if cost > 0:
		warning.text += "   →   ×%.1f" % (1.0 / GameConfig.get_turret_upgrade_interval_factor(level + 1))
	var shortage := cost > materials
	note.text = message
	if message.is_empty():
		note.text = "建材还差 %d" % (cost - materials) if shortage else "升级会缩短开火间隔"
	if cost <= 0 and message.is_empty():
		note.text = "炮塔已升至最高等级"
	var build := int(DevelopmentState.Mode.CONSTRUCTION)
	gather.visible = shortage and dev.can_enter(me, build)
	gather.disabled = dev.mode(me) == build
	gather.text = "收集中" if gather.disabled else "收集建材"
	upgrade.disabled = cost <= 0 or shortage or not message.is_empty()
	upgrade.text = "已满级" if cost <= 0 else "升至 Lv.%d  ·  %d 建材" % [level + 2, cost]


func _upgrade() -> void:
	var me: int = panel._ff()
	if mode != Mode.OWN or not _available() or not Orders.allowed(main, me) or not message.is_empty() \
			or not is_instance_valid(selected_gun) or selected_gun.is_destroyed or selected_gun.faction_id != me:
		return
	var id: int = main.runtime.turret_roster.id_of(selected_gun)
	var result: Dictionary = main.upgrade_turret(id, me, Orders.HUMAN)
	if result.ok:
		message = "升级完成  ·  消耗 %d 建材" % result.cost
	panel._refresh()


func _gather() -> void:
	if mode == Mode.OWN and _available() and is_instance_valid(selected_gun) and not selected_gun.is_destroyed:
		panel._on_direction_pressed(int(DevelopmentState.Mode.CONSTRUCTION))


func _raid() -> void:
	if not _available() or mode != Mode.INTEL or not raid.visible or raid.disabled:
		return
	if not armed:
		var me: int = panel._ff()
		var d: DiplomacyState = main.runtime.diplomacy
		var gun = main.runtime.turrets.get(me)
		if not is_instance_valid(gun) or gun.is_destroyed or d.ally[me] != focus_id or not d.can_betray(me, main.match_tick):
			return
		d.preparing_side = me
		d.preparing_gun = gun.get_instance_id()
		armed = true
		hold_start = -1
		refresh()
		return
	var held := hold_start >= 0 and Time.get_ticks_msec() - hold_start >= HOLD_MS
	hold_start = -1
	if held and Orders.strike(main, panel._ff(), focus_id, Orders.HUMAN):
		close()
	else:
		refresh()


func _raid_card(d: DiplomacyState, me: int) -> void:
	var ticks := d.protection_remaining(me, main.match_tick)
	var blocked := ""
	if ticks > 0:
		blocked = "保护期还剩 %d 秒" % ceili(ticks / 60.0)
	elif not d.sector.is_empty():
		blocked = "进攻指令冷却中"
	elif main.runtime.turrets[me].is_destroyed or not main._diplomacy_faction_alive(focus_id):
		blocked = "主炮已毁"
	raid.disabled = not blocked.is_empty()
	if raid.disabled:
		_disarm()
	var trait_name := DiplomacyState.Joint.personality(main, focus_id)
	warning.text += "  ·  " + trait_name
	if d.joint[focus_id].risk >= 0:
		var reason := "忌惮我方扩张" if d.joint[focus_id].runaway == 1 else "看我方虚弱"
		warning.text = "%s · %s，考虑背盟" % [trait_name, reason]
		warning.add_theme_color_override("font_color", FOE)
	raid.text = "准备突袭  ·  暂停主炮连发" if blocked.is_empty() else "突袭  ·  " + blocked
	if armed:
		var ammo: int = main.runtime.fire_system.available(me)
		note.text = "主炮待命  ·  可用 %d 发  ·  转攻 4 秒\n背盟会失信于盟友和援军。关闭取消。" % ammo
		raid.disabled = ammo <= 0
		if raid.disabled:
			hold_start = -1
			raid.text = "请先解除蓄能保留" if main.is_faction_stockpiling(me) else "等待补充火力"
			return
		raid.text = "长按 0.65 秒后松开背盟"
		if raid.button_pressed and hold_start >= 0:
			var elapsed := Time.get_ticks_msec() - hold_start
			raid.text = "松开发起突袭" if elapsed >= HOLD_MS else "准备中  %d%%" % floori(elapsed * 100.0 / HOLD_MS)


func _discuss() -> void:
	if not _available() or mode != Mode.INTEL or armed:
		return
	var d: DiplomacyState = main.runtime.diplomacy
	var me: int = panel._ff()
	if d.ally[me] != focus_id:
		return
	negotiating = not negotiating
	intent = ""
	message = ""
	treaty_start = d.alliance_started_tick[me]
	refresh()


func _amend(kind: String) -> void:
	if not negotiating or mode != Mode.INTEL or not _available() or armed:
		return
	var me: int = panel._ff()
	if main.runtime.diplomacy.alliance_started_tick[me] != treaty_start:
		close()
		return
	if not DiplomacyState.Terms.reason(main, me, focus_id, kind).is_empty():
		refresh()
		return
	if intent != kind:
		intent = kind
		refresh()
		return
	if DiplomacyState.Terms.agree(main, me, focus_id, kind, Orders.HUMAN, treaty_start):
		intent = ""
		negotiating = false
		message = {"renew": "续约成功 · 延长 30 秒，保护 10 秒", "mutual": "互援生效 · 空仓时自动补给", "peace": "已和平解盟 · 20 秒后可再议"}[kind]
		if kind == "peace":
			mode = Mode.RECEIPT
	panel._refresh()


func _treaty_card(d: DiplomacyState, me: int, campaign: bool) -> void:
	credit.visible = campaign and mode == Mode.INTEL and not armed
	if credit.visible:
		credit.text = "对方  " + DiplomacyState.Terms.credit(d, focus_id)
	discuss.visible = credit.visible and d.ally[me] == focus_id and main.runtime.ai_state.is_ai(focus_id)
	if not discuss.visible or d.alliance_started_tick[me] != treaty_start:
		negotiating = false
		intent = ""
	amendments.visible = negotiating
	note.custom_minimum_size.y = 50 if negotiating else 0
	if not discuss.visible:
		return
	var left := d.remaining(me, main.match_tick)
	var pact: bool = d.terms[me].mutual
	discuss.text = "返回战场指令" if negotiating else "协商盟约"
	if not negotiating:
		if pact:
			discuss.text += "  ·  互援" + ("已履行" if d.supplied[me] else "待命")
		elif left > 0 and left <= DiplomacyState.Terms.WINDOW and d.terms[me].renewed < 0:
			discuss.text += "  ·  可议续约"
		return
	controls.hide()
	raid.hide()
	title.text = panel._faction_name(focus_id) + "   /   协商盟约"
	stats.text = "合围%s   剩余 %d 秒" % [panel._faction_name(d.goal(me)), ceili(left / 60.0)] if left > 0 else "双方停火中"
	warning.text = "我方储备 %d    盟友储备 %d" % [main.runtime.development.reserve.balance(me), main.runtime.development.reserve.balance(focus_id)]
	var captions := DiplomacyState.Terms.LABELS
	var details := {"peace": "立即恢复交战，20 秒后可再议。\n土地不退，信用不扣。",
		"renew": "延长 30 秒，双方获 10 秒保护。\n援助次数不重置。",
		"mutual": "盟友空仓时我方花 %d 储备补 8 火力。\n双方各一次，储备不足时等待。" % Campaign.aid_cost(main.runtime, me)}
	for kind in treaty_buttons:
		var btn: Button = treaty_buttons[kind]
		btn.visible = kind == "peace" or left > 0
		var reason := DiplomacyState.Terms.reason(main, me, focus_id, kind)
		btn.disabled = not reason.is_empty()
		if btn.disabled and intent == kind:
			intent = ""
		btn.text = ("确认" if intent == kind else "") + str(captions[kind])
		btn.add_theme_color_override("font_color", GOLD if intent == kind else UI.TEXT)
		if btn.disabled:
			btn.text = str({"mutual": "互援", "renew": "续约", "peace": "解盟"}[kind]) + " · " + reason
			if reason in ["互援已生效", "本次合围已续约", "最后 15 秒可续约", "不能替援军续约"]:
				btn.text = reason
		btn.tooltip_text = details[kind]
	note.text = details.get(intent, "点选条款查看代价，再次点击确认。")
	if intent.is_empty() and pact:
		note.text = "互援 · 我方%s，盟友%s" % ["已供弹" if d.supplied[me] else "待命", "已供弹" if d.supplied[focus_id] else "待命"]


func _supply() -> void:
	if mode != Mode.INTEL or not _available() or armed:
		return
	if Campaign.send_aid(main, panel._ff(), focus_id, Orders.HUMAN):
		message = "已送达%s  ·  火力 +%d" % [panel._faction_name(focus_id), Campaign.AID]
	panel._refresh()


func _request() -> void:
	if mode == Mode.INTEL and _available() and Orders.request_aid(main, panel._ff(), focus_id):
		message = "支援抵达  ·  我方火力 +%d" % Campaign.AID
	panel._refresh()


func _front_card(me: int) -> void:
	title.text = "进攻%s边境" % panel._faction_name(focus_id)
	title.add_theme_color_override("font_color", GOLD)
	stats.text = "锁定此方向 4 秒    每 12 秒可下令"
	var fs = main.runtime.fire_system
	warning.text = "可用火力 %d  ·  合围集火优先" % fs.assignable(me)
	if fs.opening_ticks_left > 0:
		warning.text = "首轮火力 %d  ·  装填后进攻" % fs.assignable(me)
	warning.add_theme_color_override("font_color", UI.TEXT)
	var reason := Orders.reason(main, me, focus_id, target_cell)
	note.text = reason if not reason.is_empty() else "按原射速消耗火力，不保证命中"
	attack.disabled = not reason.is_empty()


func _declare(guard: bool) -> void:
	if not _available() or mode not in [Mode.OWN, Mode.INTEL] or not main.runtime.contest is Court:
		return
	if main.runtime.contest.declare(main, Court.Envoys.PROTECT if guard else focus_id):
		close()


func _secret() -> void:
	if not _available() or mode != Mode.INTEL or not main.runtime.contest is Court:
		return
	if main.runtime.contest.secret_choices(main, focus_id).is_empty():
		return
	ally = focus_id
	mode = Mode.PICK_SECRET
	hover = -1
	refresh()


func _review_letter(id: int) -> void:
	foe = id
	terms_shown = main.runtime.contest.bargain(main, ally, foe)
	mode = Mode.BARGAIN
	hover = -1
	candidates.clear()
	refresh()


func read_offer(index: int) -> void:
	if not visible or not _available() or not main.runtime.contest is Court:
		return
	var court = main.runtime.contest
	var q: Dictionary = court.offers.quote(court, main, index)
	if q.is_empty():
		return
	inspect_gun(q.partner)
	ally = q.partner
	foe = q.foe
	terms_shown = q
	mode = Mode.BARGAIN
	refresh()


func _decline_letter() -> void:
	if mode == Mode.BARGAIN and terms_shown.has("sent") and _available():
		var offers = main.runtime.contest.offers
		if offers.at == terms_shown.sent and terms_shown.index < offers.bids.size():
			offers.bids.remove_at(terms_shown.index)
	close()


func _counter_letter() -> void:
	if not _available() or mode != Mode.BARGAIN or not terms_shown.has("partner") or terms_shown.alternative < 0:
		return
	var court = main.runtime.contest
	if terms_shown.has("sent"):
		if court.offers.at != terms_shown.sent:
			close()
			return
		terms_shown = court.offers.quote(court, main, terms_shown.index, not terms_shown.counter)
	else:
		terms_shown = court.bargain(main, ally, foe, not terms_shown.counter)
	refresh()


func _split_card(court, q: Dictionary, blocked: String, delay: int) -> void:
	var reason: String = court.offers.blocked(court, main, q, true)
	share_letter.disabled = not reason.is_empty()
	share_letter.tooltip_text = reason
	share_letter.text = "平分火力  ·  各得 %d" % (q.grant / 2)
	send.text = "全收火力  ·  我得 %d" % q.grant
	warning.text += "\n对方出 %d 储备换火力" % q.grant
	if send.disabled and share_letter.disabled:
		note.text = blocked
		return
	warning.text += "\n自动列阵，最快 %d 秒开火" % ceili(delay / 60.0)
	var fs = main.runtime.fire_system
	var available: int = fs.available(ally) + fs.emit_accum[ally]
	var hint := "对方余 %d 火力" % available if available else "对方缺弹，平分可补弹"
	if send.disabled:
		hint = "我方只能装下半份"
	elif share_letter.disabled:
		hint = reason
	elif fs.is_stockpiling(ally) and not available:
		hint = "对方蓄火，可能延迟"
	elif fs.is_stockpiling(main.runtime.human_faction):
		hint = "我方蓄火，可能延迟"
	note.text = hint + "\n首炮前撤令或改攻会失信"


func _bargain_card() -> void:
	var rt = main.runtime
	var court = rt.contest
	var q := terms_shown
	var name_from: String = panel._faction_name(ally)
	var target: String = panel._faction_name(foe)
	var blocked: String = court.bargain_block(rt, q)
	if q.has("sent"):
		blocked = court.offers.blocked(court, main, q)
	elif court.bargain(main, ally, foe, q.get("counter", false)) != q:
		blocked = "条件已变，请重新询价。"
	if counter_letter.visible:
		counter_letter.text = "改让" + Court.GATES[q.alternative] if q.counter else "保留门楼  ·  改谈 12 储备"
	title.text = name_from + "的回信"
	if q.has("sent"):
		title.text = "%s来信  %d秒" % [name_from, ceili(court.offers.left(main.match_tick) / 60.0)]
	title.add_theme_color_override("font_color", FRIEND)
	stats.text = "共攻%s  ·  密约 32 秒" % target
	if q.has("sent") and court.offers.bids.size() == 2:
		stats.text = "二选一  ·  共攻%s 32 秒" % target
	warning.add_theme_color_override("font_color", UI.TEXT)
	send.disabled = not blocked.is_empty()
	send.text = "同意共攻" + target
	cells = q.get("cells", [])
	var wait := ceili(maxi(0, court.times[ally] + Court.RESET - main.match_tick) / 60.0)
	var action := "集火冷却 %d 秒" % wait if wait else "可立即集火"
	if court._attacking(ally, foe, main.match_tick):
		action = "正在集火"
	if q.has("reason") or q.is_empty():
		stats.text = "暂不共攻" + target
		warning.text = "未成交  ·  没有支出"
		send.hide()
	elif q.has("grant"):
		warning.text = name_from + action
		var delay := Court.Volley.delay(court, ally, foe, main.match_tick)
		if share_letter.visible:
			_split_card(court, q, blocked, delay)
			return
		if q.grant > 0:
			warning.text += "\n对方付%d储备，你得%d火力" % [q.grant, q.grant]
		else:
			warning.text += "\n双方共同出兵，不付援金。"
		var missing := ""
		if not court.volley.armed(rt, ally):
			missing = name_from + "缺弹"
		if not q.grant and not court.volley.armed(rt, rt.human_faction):
			missing = "我方缺弹" if missing.is_empty() else "双方缺弹"
		var timing := "自动列阵 %d 秒"
		send.text = ("收援" if q.grant else "应约") + "  ·  " + (timing % ceili(delay / 60.0))
		var hint := "缺弹最多再等 5 秒" if missing.is_empty() else missing + "，最多等 5 秒"
		note.text = blocked if not blocked.is_empty() else hint + ("\n首炮前撤令或改攻会失信" if q.grant else "")
		if foe == 0 and blocked.is_empty():
			warning.text += "\n首轮穿境，同击一墙破甲"
		return
	elif q.gate >= 0:
		var gate: String = Court.GATES[q.gate]
		warning.text = "把%s交给我，我替你护驾。" % gate
		send.text = "让出%s  ·  移交 5 格" % gate
		if q.risk:
			warning.text += "\n对方将控两门，破城可能独胜！"
			warning.add_theme_color_override("font_color", FOE)
	elif q.aid > 0:
		stats.text += "\n我方储备 %d" % rt.development.reserve_balance(panel._ff())
		warning.text = "你付%d储备，对方得%d火力" % [q.aid, q.aid]
		if q.aid == 4:
			warning.text += "\n合作价  ·  少付 4 储备"
		send.text = "确认增援  ·  支付 %d 储备" % q.aid
	else:
		warning.text = "目标一致，我愿出兵。"
	if not blocked.is_empty():
		note.text = blocked
		return
	note.text = name_from + action + "，不停火。\n签约后点「发起合击」"
	if q.gate >= 0 or q.aid > 0:
		note.text += "\n成交即付，不退还。"


func _court_attack() -> void:
	if mode == Mode.INTEL and main.runtime.contest is Court and main.runtime.contest.command(main, focus_id):
		close()


func _attack() -> void:
	if mode == Mode.FRONT and _available() and Orders.direct(main, panel._ff(), focus_id, target_cell):
		close()
	panel._refresh()


func _screen_cell(cell: Vector2i) -> Vector2:
	var field = main.runtime.battlefield
	return field.get_global_transform_with_canvas() * ((Vector2(cell) + Vector2.ONE * 0.5) * field.cell_size)


func _draw_sector(cell: Vector2i, seconds: float, rush := false) -> void:
	var gun = main.runtime.turrets.get(panel._ff())
	if not is_instance_valid(gun) or gun.is_destroyed:
		return
	var a: Vector2 = gun.get_global_transform_with_canvas().origin
	var b := _screen_cell(cell)
	var axis := a.direction_to(b)
	var tip := b - axis * 13
	var waiting: bool = seconds >= 0 and not main.runtime.diplomacy.orders.get(panel._ff(), {}).get("sector", false)
	var color := FRIEND if rush else (GOLD if seconds < 0.0 else (UI.TEXT_MUTED if waiting else FOE))
	if a.distance_to(b) > 56:
		draw_dashed_line(a + axis * 28, tip, INK, 4, 8)
		draw_dashed_line(a + axis * 28, tip, color, 2, 8)
		draw_colored_polygon(PackedVector2Array([tip, tip - axis.rotated(0.52) * 14, tip - axis.rotated(-0.52) * 14]), color)
	for i in 4:
		var angle := i * PI * 0.5
		draw_arc(b, 12, angle + 0.2, angle + 1.37, 10, INK, 5, true)
		draw_arc(b, 12, angle + 0.2, angle + 1.37, 10, color, 2.5, true)
	if seconds >= 0:
		var pos := b + Vector2(-41, 18 if b.y < 140 else -42)
		draw_rect(Rect2(pos, Vector2(82, 22)), INK)
		var label := "合围优先" if waiting else "进攻 %.1f 秒" % seconds
		if rush:
			var stock = main.runtime.fire_system
			label = ("待弹 %.1f 秒" if stock != null and stock.assignable(panel._ff()) == 0 else "抢地 %.1f 秒") % seconds
		draw_string(ThemeDB.fallback_font, pos + Vector2(7, 16), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, color)


func _quote_truce() -> void:
	ally = focus_id
	foe = -1
	mode = Mode.QUOTE
	refresh()


func _pick(against: bool) -> void:
	foe = focus_id if against else -1
	ally = -1 if against else focus_id
	mode = Mode.PICK_ALLY if against else Mode.PICK_FOE
	hover = -1
	refresh()


func _price(value: int) -> void:
	tier = value
	message = ""
	pressed_cells = []
	refresh()


func _next_price() -> int:
	if mode != Mode.RECEIPT or declined_count <= 0 or ally < 0:
		return -1
	for next in range(tier + 1, 3):
		var terms: Dictionary = main.get_diplomacy_proposal_terms(panel._ff(), ally, next, foe)
		if terms.ok and terms.cells.size() > declined_count:
			return next
	return -1


func _retarget() -> void:
	if not _available() or mode != Mode.RECEIPT or declined_count <= 0 or foe < 0:
		return
	declined_count = 0
	message = ""
	tier = 1
	_pick(false)


func _revise() -> void:
	if not _available():
		close()
		return
	var next := _next_price()
	if next >= 0:
		declined_count = 0
		mode = Mode.QUOTE
		_price(next)
	else:
		refresh()


func _send(share := false) -> void:
	if share and (mode != Mode.BARGAIN or not terms_shown.has("sent")):
		return
	if mode == Mode.BARGAIN and _available():
		var court = main.runtime.contest
		var accepted: bool = court.offers.accept(court, main, terms_shown, share) if terms_shown.has("sent") else court.accept_bargain(main, terms_shown)
		if accepted:
			var detail: String = "共攻" + panel._faction_name(foe) + " 32 秒"
			if share:
				detail += " · 双方火力各 +%d" % (terms_shown.grant / 2)
			elif terms_shown.get("grant", 0) > 0:
				detail += " · 火力 +%d" % terms_shown.grant
			elif terms_shown.gate >= 0:
				detail += " · 已让" + Court.GATES[terms_shown.gate]
			elif terms_shown.aid:
				detail += " · 已付 %d 储备" % terms_shown.aid
			main._show_center_banner(panel._faction_name(ally) + "应约", detail, FRIEND, true)
			close()
		else:
			refresh()
		return
	if mode != Mode.QUOTE or not _available():
		close()
		return
	var me: int = panel._ff()
	var fresh: Dictionary = main.get_diplomacy_proposal_terms(me, ally, tier, foe)
	if not fresh.ok or cells != fresh.cells or (not pressed_cells.is_empty() and pressed_cells != fresh.cells):
		pressed_cells = []
		message = "边境有变，请核对新的金色斜纹"
		refresh()
		return
	var actor := int(FactionAIState.Controller.HUMAN)
	var result: Dictionary = main.propose_alliance(me, ally, actor, tier, foe)
	declined_count = 0
	if result.accepted:
		main._confirm_player_action(me, actor, "合围" if foe >= 0 else "停火")
		message = "盟约已生效 · 让出 %d 格" % result.cells
	elif result.pending:
		message = "提案已送达，等待对方回应"
	elif result.has("evaluation"):
		declined_count = fresh.cells.size()
		message = "对方拒绝停火 · 可加价或换一家" if foe < 0 else "提议被拒绝 · " + str(result.evaluation.reason)
	else:
		message = panel._diplomacy_reason(result.reason, ally, me)
	cells = []
	pressed_cells = []
	mode = Mode.RECEIPT
	focus_id = ally
	panel._refresh()
	refresh()


func _choices(me: int, against: bool, first_only := false) -> Array[int]:
	var options: Array[int] = []
	for id in main.runtime.faction_count:
		if id in [me, focus_id] or not _alive(id):
			continue
		if not against or main.get_diplomacy_proposal_terms(me, id, 1, focus_id).ok:
			options.append(id)
			if first_only:
				break
	return options


# Only estimate the direct approach. The actual decision uses impact vectors.
func _flank_angle(partner: int, target: int) -> int:
	var guns = main.runtime.turrets
	var origin = guns.get(panel._ff())
	var wing = guns.get(partner)
	var enemy = guns.get(target)
	for gun in [origin, wing, enemy]:
		if not is_instance_valid(gun) or gun.is_destroyed:
			return -1
	var a: Vector2 = enemy.global_position - origin.global_position
	var b: Vector2 = enemy.global_position - wing.global_position
	return roundi(absf(rad_to_deg(a.angle_to(b))))


func _threat(me: int, id: int) -> void:
	var rt = main.runtime
	var d: DiplomacyState = rt.diplomacy
	var area: int = rt.battlefield.owner_counts.get(id, 0)
	var own: int = rt.battlefield.owner_counts.get(me, 0)
	stats.text = "领土 %d 格    火力 %d    存活炮塔 %d" % [area, main.get_faction_fire_inventory(id), rt.turret_roster.live_ids(id).size()]
	var goal := d.goal(id)
	var group := PackedStringArray()
	for side in d.group(id):
		if side != id:
			group.append("我方" if side == me else panel._faction_name(side))
	warning.add_theme_color_override("font_color", FOE if goal == me else UI.TEXT)
	if goal == me:
		var phase: int = (main.match_tick - d.alliance_started_tick[d.host(id)]) % DiplomacyState.SALVO_PERIOD
		var active := phase < DiplomacyState.SALVO_TICKS
		var left := d.remaining(id, main.match_tick)
		var next := DiplomacyState.SALVO_PERIOD - phase
		var timing := "正集火" if active else ("%.1f 秒后集火" % (next / 60.0) if next < left else "即将结束")
		warning.text = "正与%s合围我方 · %s" % ["、".join(group), timing]
	elif goal >= 0:
		warning.text = "与%s合围%s" % ["、".join(group), panel._faction_name(goal)]
	elif not group.is_empty():
		warning.text = "与%s停火中" % "、".join(group)
	else:
		warning.text = "暂无盟约  ·  " + ("领土相当" if own == area else "比我方%s %d 格" % ["多" if area > own else "少", absi(area - own)])


func refresh() -> void:
	var sector := _sector_left()
	if is_instance_valid(main) and main.runtime.contest is Court and not main.runtime.contest.rush.is_empty():
		sector = 1
	if sector > 0 or showing_sector:
		queue_redraw()
	showing_sector = sector > 0
	if mode == Mode.CLOSED:
		return
	if not _available() or not _alive(focus_id) or (ally >= 0 and not _alive(ally)) or (foe >= 0 and not _alive(foe)):
		close()
		return
	if mode == Mode.BARGAIN and terms_shown.has("sent"):
		var offers = main.runtime.contest.offers
		if offers.at != terms_shown.sent or offers.left(main.match_tick) == 0:
			close()
			return
	var me: int = panel._ff()
	var d: DiplomacyState = main.runtime.diplomacy
	var picking := mode in [Mode.PICK_ALLY, Mode.PICK_FOE, Mode.PICK_SECRET]
	var campaign := Campaign.enabled(main.runtime)
	card.visible = not picking
	hint.visible = picking
	queue_redraw()
	if picking:
		if mode == Mode.PICK_SECRET:
			candidates = main.runtime.contest.secret_choices(main, ally)
		else:
			candidates = _choices(me, mode == Mode.PICK_ALLY)
		if mode == Mode.PICK_FOE and not main.get_diplomacy_proposal_terms(me, ally).ok:
			candidates.clear()
		if candidates.is_empty():
			instruction.text = "局势有变，暂无可选阵营"
		elif mode == Mode.PICK_SECRET:
			instruction.text = "密约%s   ·   点红圈选目标" % panel._faction_name(ally)
			if main.runtime.contest.ai_level == Court.STRATEGIC:
				instruction.text += "，先看条件"
		elif mode == Mode.PICK_ALLY:
			instruction.text = "合围%s    点亮圈炮塔选盟友" % panel._faction_name(foe)
		else:
			instruction.text = "联合%s    点亮圈炮塔选目标" % panel._faction_name(ally)
		hint.reset_size()
		hint.position = Vector2(10, 100) if main.runtime.contest is Court else ((size - hint.size) * 0.5).floor()
		return
	title.text = "%s · %s   /   战场情报" % [panel._faction_name(focus_id), main.commander_name(focus_id)]
	title.add_theme_color_override("font_color", GameConfig.faction_color(focus_id).lightened(0.56))
	if mode in [Mode.INTEL, Mode.RECEIPT]:
		_threat(me, focus_id)
	var friend := mode == Mode.INTEL and d.are_allies(me, focus_id)
	var court = main.runtime.contest
	court_actions.visible = court is Court and mode in [Mode.OWN, Mode.INTEL] and not armed and not negotiating
	if court_actions.visible:
		var talking: bool = court.diplomacy.speaking(me, main.match_tick)
		protect.visible = mode == Mode.OWN or focus_id == 0
		protect.text = "召集护驾" if me == 0 else "宣誓护驾"
		protect.disabled = talking
		denounce.visible = mode == Mode.INTEL and not friend
		denounce.text = "借刀讨伐" if court.card == Court.Cards.LURE and not court.spent else "号召讨伐"
		denounce.disabled = talking
		whisper.visible = mode == Mode.INTEL
		whisper.disabled = court.secret_choices(main, focus_id).is_empty()
		var left: int = court.diplomacy.remaining(main.match_tick)
		whisper.text = "密约 %d秒" % ceili(left / 60.0) if left else "密约"
		if not left and court.ai_level == Court.STRATEGIC:
			whisper.text = "谈密约"
	court_fire.visible = mode == Mode.INTEL and court is Court and not friend
	if mode == Mode.INTEL and court is Court:
		var subject: String = panel._faction_name(focus_id)
		if focus_id == 0:
			subject += "王城"
		title.text = subject + "  ·  " + court.clue(focus_id) + "  /  攻城 %d 次" % court.sieges[focus_id]
		var env = court.diplomacy
		if env.words[focus_id].at >= 0:
			var proof: String = env.proof_label(focus_id, main.match_tick)
			warning.text += "\n上次宣言   " + env.statement(focus_id) + " · " + proof
		court_fire.disabled = not court.ready(main, me) or not main._diplomacy_faction_alive(focus_id)
		var target := "辅助塔" if main.runtime.turrets[focus_id].is_destroyed else "主炮"
		if court_fire.disabled:
			court_fire.text = "集火令暂不可用"
		elif court.pending != Court.NONE:
			court_fire.text = "撤销待发集火" if court.pending == focus_id else "改攻%s  ·  10 秒" % target
		elif focus_id == 0 and not main.runtime.turrets[0].is_destroyed:
			court_fire.text = "我方集火王城主炮  ·  持续 10 秒"
		else:
			court_fire.text = "下令集火%s  ·  10 秒" % target
	controls.visible = mode in [Mode.OWN, Mode.FRONT] or (friend and campaign)
	# Hiding a pressed Button cancels the pending release, even if it is
	# shown again during the same refresh. Only change visibility on transitions.
	raid.visible = friend and campaign and d.ally[me] == focus_id and d.goal(me) >= 0 and not negotiating
	if not raid.visible:
		_disarm()
		request.visible = friend and campaign
	attack.visible = mode == Mode.FRONT
	policy.visible = mode == Mode.OWN
	upgrade.visible = mode == Mode.OWN
	if mode != Mode.OWN:
		gather.hide()
	actions.visible = mode == Mode.INTEL and not friend
	prices.visible = mode == Mode.QUOTE and campaign
	send.visible = mode == Mode.QUOTE or (mode == Mode.BARGAIN and terms_shown.has("partner"))
	counter_letter.visible = mode == Mode.BARGAIN and terms_shown.get("alternative", -1) >= 0
	share_letter.visible = mode == Mode.BARGAIN and Court.Offers.can_share(terms_shown)
	decline_letter.visible = mode == Mode.BARGAIN and terms_shown.has("sent")
	revise.visible = campaign and _next_price() >= 0
	retarget.visible = campaign and mode == Mode.RECEIPT and declined_count > 0 and foe >= 0 \
		and main.get_diplomacy_proposal_terms(me, ally).ok
	revise.get_parent().visible = revise.visible or retarget.visible
	if mode == Mode.OWN:
		_own_card(me)
		if mode == Mode.CLOSED:
			return
	elif mode == Mode.FRONT:
		_front_card(me)
	elif mode == Mode.INTEL:
		var terms: Dictionary = main.get_diplomacy_proposal_terms(me, focus_id)
		truce.disabled = not terms.ok
		enlist.visible = campaign
		enlist.disabled = not terms.ok
		surround.visible = campaign
		surround.disabled = not campaign or d.has_ally(me) or _choices(me, true, true).is_empty()
		note.text = "可谈判 · 可让边境 %d 格" % terms.eligible.size() if terms.ok else panel._diplomacy_reason(terms.reason, focus_id, me)
		if court is Court and terms.ok and not friend and (court.card != Court.Cards.LURE or court.spent):
			note.text = "可让 %d 格  ·  讨伐不自动开炮" % terms.eligible.size()
		if d.are_allies(me, focus_id):
			note.text = "我方盟友"
			if campaign:
				var reason := Orders.aid_reason(main, me, focus_id)
				request.disabled = not reason.is_empty()
				var reserve: int = main.runtime.development.reserve.balance(me)
				var fs = main.runtime.fire_system
				var pledged: bool = d.terms[me].mutual and d.ally[me] != focus_id
				var cost := Campaign.aid_cost(main.runtime, me)
				supply.disabled = pledged or d.supplied[me] or reserve < cost or fs.inventory[focus_id] + Campaign.AID > fs.inventory_cap()
				supply.text = "已承诺他方" if pledged else ("已增援" if d.supplied[me] else "增援  −%d 储备" % cost)
				supply.tooltip_text = "消耗 %d 储备给盟友补充 8 火力，每份盟约限一次。我方储备 %d" % [cost, reserve]
				note.text = reason if not reason.is_empty() else "盟友消耗 8 储备 · 本次盟约限一次"
				if not message.is_empty():
					note.text = message
		elif d.goal(focus_id) == me:
			note.text = "合围还剩 %d 秒" % ceili(d.remaining(focus_id, main.match_tick) / 60.0)
			if not surround.disabled:
				note.text += "   ·   可邀请邻国反击"
		elif not surround.disabled and not terms.ok:
			note.text = "不能结盟，仍可谈密约共攻" if whisper.visible and not whisper.disabled else "不能结盟，可邀邻国围攻他"
	elif mode == Mode.BARGAIN:
		_bargain_card()
	elif mode == Mode.QUOTE:
		var terms: Dictionary = main.get_diplomacy_proposal_terms(me, ally, tier, foe)
		cells = terms.cells
		var plan := "与%s停火" % panel._faction_name(ally) if foe < 0 else "联合%s合围%s" % [panel._faction_name(ally), panel._faction_name(foe)]
		title.text = plan
		title.add_theme_color_override("font_color", GOLD)
		stats.text = "合围 60 秒    前 15 秒不可背盟" if foe >= 0 else "对方接受后让地，解除盟约时不退"
		warning.text = "首轮开路，之后蓄火穿境不占地" if foe >= 0 else "停火期间双方无法互相攻击"
		warning.add_theme_color_override("font_color", UI.TEXT)
		if foe >= 0:
			var angle := _flank_angle(ally, foe)
			if angle >= 0:
				warning.text += "\n预计夹角 %d° · %s" % [angle, "适合交叉破防" if angle >= DiplomacyState.Joint.MIN_ANGLE else "直射不足 60°"]
		send.disabled = not terms.ok
		send.text = "确认提议  ·  让出 %d 格" % cells.size() if terms.ok else "暂不可提议"
		note.text = (message if not message.is_empty() else "金色斜纹是将让出的土地") if terms.ok else panel._diplomacy_reason(terms.reason, ally, me)
		if campaign:
			for i in 3:
				var btn: Button = prices.get_child(i)
				var offer: Dictionary = terms if i == tier else main.get_diplomacy_proposal_terms(me, ally, i, foe)
				btn.text = ["少量", "标准", "高价"][i] + " %d" % offer.count
				btn.set_pressed_no_signal(i == tier)
				btn.disabled = not offer.ok
	else:
		note.text = message
		if campaign and declined_count > 0:
			if foe >= 0:
				title.text = "邀%s合围%s" % [panel._faction_name(ally), panel._faction_name(foe)]
			if not revise.visible:
				note.text = message.replace("或加价", "").replace("，可提高让地", "")
	if raid.visible:
		_raid_card(d, me)
		request.visible = not armed
	supply.visible = request.visible and friend and campaign
	_treaty_card(d, me, campaign)
	_place()


# The note wraps after the first container layout. Shrink the popup as
# soon as its real line count is known, before the next simulation refresh.
func _fit_visible_card() -> void:
	if card.is_visible_in_tree() and mode != Mode.CLOSED and _available():
		_place()


func _place() -> void:
	# Live status can change in the middle of a hold. Keep the release target
	# under the pointer until the command is cancelled or released.
	if armed and raid.button_pressed and hold_start >= 0:
		return
	var width := 276.0
	if mode == Mode.BARGAIN and main.runtime.current_layout.has("court_cabinets"):
		for cabinet in main.runtime.current_layout.court_cabinets.values():
			width = minf(width, maxf(206, size.x - 16 - cabinet.end.x))
	warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if width < 276 else TextServer.AUTOWRAP_OFF
	card.custom_minimum_size.x = width
	card.reset_size()
	var points := _anchors()
	if not points.has(focus_id):
		close()
		return
	var p: Vector2 = _screen_cell(target_cell) if mode == Mode.FRONT else points[focus_id]
	var end := size - card.size - Vector2(10, 54)
	if not panel._compact:
		end.x = minf(end.x, panel._command_panel.position.x - card.size.x - 10)
	# Keep the live dispatch strip clear, including during both confirmation clicks.
	var start := Vector2(10, 164 if discuss.visible and end.y >= 164 else 96)
	if main.runtime.current_layout.has("court_column"):
		start.x = minf(end.x, main.runtime.current_layout.court_column.end.x + 8)
	end = end.max(start)
	if mode == Mode.BARGAIN:
		# Keep the two payment buttons under the pointer when the land
		# overlay or reserve balance changes the size of the letter.
		card.position = Vector2(end.x, clampf(size.y * 0.76 - card.size.y, start.y, end.y)).floor()
		return
	var best := INF
	var field = main.runtime.battlefield
	var xf: Transform2D = field.get_global_transform_with_canvas()
	# Leave the offered cells visible, including on rotated boards.
	var offsets := [Vector2(42, -card.size.y / 2), Vector2(-42 - card.size.x, -card.size.y / 2),
		Vector2(-card.size.x / 2, 42), Vector2(-card.size.x / 2, -42 - card.size.y)]
	# An adjacent enemy may be beside our own gun. A diagonal placement
	# leaves both muzzles and the command target visible.
	for x in [42, -42 - card.size.x]:
		offsets.append(Vector2(x, -42 - card.size.y))
		offsets.append(Vector2(x, 42))
	var me: int = panel._ff()
	var chambers: Array = main._chamber_screen_rects()
	offsets.append_array([Vector2(start.x - p.x, -card.size.y / 2), Vector2(end.x - p.x, -card.size.y / 2)])
	if not cells.is_empty():
		offsets.append_array([start - p, end - p, Vector2(start.x, end.y) - p, Vector2(end.x, start.y) - p])
	for offset in offsets:
		var pos: Vector2 = (p + offset).clamp(start, end)
		var area := Rect2(pos, card.size).grow(30)
		var score := pos.distance_to(p + offset) + p.distance_to(pos + card.size / 2) * 0.2
		if mode == Mode.FRONT and area.has_point(p):
			score += 2000
		if panel.settlement.visible and area.intersects(panel.settlement.card.get_rect()):
			score += 2000
		for chamber in chambers:
			if Rect2(pos, card.size).intersects(chamber):
				score += 130
		for cell in cells:
			if area.has_point(xf * ((Vector2(cell) + Vector2.ONE * 0.5) * field.cell_size)):
				score += 2000
		for id in points:
			if area.has_point(points[id]):
				score += 1000 if id in [me, focus_id, ally, foe] else 250
		if score < best:
			best = score
			card.position = pos.floor()


func _sector_left() -> int:
	if main.runtime.diplomacy == null:
		return 0
	var order: Dictionary = main.runtime.diplomacy.sector
	if order.is_empty() or order.get("ended", false):
		return 0
	return maxi(0, order.start + Orders.DURATION - main.match_tick)


func _draw() -> void:
	if not _available():
		return
	if mode == Mode.FRONT:
		_draw_sector(target_cell, -1)
	elif main.runtime.contest is Court and not main.runtime.contest.rush.is_empty():
		var r: Dictionary = main.runtime.contest.rush
		_draw_sector(Vector2i(r.x, r.y), (r.start + Court.RUSH - main.match_tick) / 60.0, true)
	elif _sector_left() > 0:
		var order: Dictionary = main.runtime.diplomacy.sector
		_draw_sector(Vector2i(order.x, order.y), _sector_left() / 60.0)
	if mode == Mode.CLOSED and hover < 0:
		return
	var points := _anchors()
	if armed and points.has(panel._ff()) and points.has(focus_id):
		var a: Vector2 = points[panel._ff()]
		var b: Vector2 = points[focus_id]
		draw_dashed_line(a, b, FOE, 2.5, 8.0)
		draw_arc(b, 30, 0, TAU, 40, FOE, 2.0, true)
	tags.clear()
	var font := ThemeDB.fallback_font
	for id in points:
		var p: Vector2 = points[id]
		var selectable := mode in [Mode.PICK_ALLY, Mode.PICK_FOE, Mode.PICK_SECRET] and candidates.has(id)
		var hovered: bool = id == hover and (mode == Mode.CLOSED or selectable)
		if mode == Mode.FRONT or (id not in [focus_id, ally, foe] and not selectable and not hovered):
			continue
		var color := FOE if id == foe else (FRIEND if id == ally else GOLD)
		if selectable:
			color = FRIEND if mode == Mode.PICK_ALLY else FOE
		var radius := 25.0 if hovered else 22.0
		if selectable:
			for k in 4:
				var angle := PI * 0.25 + k * PI * 0.5
				draw_arc(p, 29, angle - 0.28, angle + 0.28, 9, INK, 6, true)
				draw_arc(p, 29, angle - 0.28, angle + 0.28, 9, color, 3, true)
		draw_arc(p, radius, 0, TAU, 48, INK, 5, true)
		draw_arc(p, radius, 0, TAU, 48, color, 2.5, true)
		var tag := ""
		if selectable:
			tag = panel._faction_name(id)
			var angle := _flank_angle(id, foe) if mode == Mode.PICK_ALLY else _flank_angle(ally, id)
			if mode != Mode.PICK_SECRET and angle >= DiplomacyState.Joint.MIN_ANGLE:
				tag += " · 夹击"
		elif mode == Mode.CLOSED and id == hover:
			tag = "我方 · 点击升级" if id == panel._ff() else panel._faction_name(id) + " · 点击外交"
		elif mode == Mode.RECEIPT and not main.runtime.diplomacy.are_allies(panel._ff(), ally):
			continue
		elif id == foe:
			tag = "目标"
		elif id == ally:
			tag = "盟友" if mode == Mode.RECEIPT and main.runtime.diplomacy.are_allies(panel._ff(), ally) else "拟邀"
		if tag.is_empty():
			continue
		var w := font.get_string_size(tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x + 14.0
		var at := p + Vector2(-w / 2, 44 if p.y < 160 else -54)
		if id == 0 and main.runtime.contest is Court:
			at = p + Vector2(34, 12)
		var label_rect := Rect2(at, Vector2(w, 22))
		if selectable:
			tags[id] = label_rect
		draw_rect(label_rect, INK)
		draw_string(font, at + Vector2(7, 16), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, color)
