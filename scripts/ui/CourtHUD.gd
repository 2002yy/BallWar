extends Control

const ArtStyle = preload("res://scripts/render/ArtStyle.gd")
const CourtArt = preload("res://scripts/render/CourtArt.gd")
const Glass = preload("res://scripts/ui/CourtGlass.gd")
const ActionSkin = preload("res://scripts/ui/CommandSkin.gd")
var keep_hint := Button.new()
var keep_point := Vector2.ZERO
var glass_mode := Glass.FROST
const Court = preload("res://scripts/RoyalCourt.gd")
const UI = preload("res://scripts/ui/NeutralTheme.gd")
const GOLD := Color("#ffda8b")
const INK := Color("#101924")
var main
var c
var _round_ids := []
var _rounds := []
# Only the four possible siege serials can own a wake. Positions are in
# battlefield coordinates so a resize never leaves a trail in screen space.
var _wakes := {}
const WAKE_TICKS := 30
var companion := preload("res://scripts/ui/CourtCompanion.gd").new()
var gate_alert := Label.new()
const Envoys = Court.Envoys
var briefing := preload("res://scripts/ui/CourtBriefing.gd").new()
var front := preload("res://scripts/ui/CourtFront.gd").new()
var brief := Label.new()
var dispatch := VBoxContainer.new()
var public_line := Label.new()
var pledge := Label.new()
var private_line := Label.new()
var clues := Button.new()
var letters: Array[Button] = []
var join := Button.new()
var load_round := Button.new()
var tactic := Button.new()
var book := preload("res://scripts/ui/CourtNotebook.gd").new()
var help := Button.new()
var shade := ColorRect.new()
var notebook_layer := CanvasLayer.new()
var markers := []
var gatehouses: Array[Button] = []
var _study := false
var _gate_owner := [-2, -2, -2]
var _taken_at := [-60, -60, -60]


func setup(battle) -> void:
	name = "Objective"
	main = battle
	glass_mode = Glass.resolve(main.court_surface(), true)
	main.court_surface_changed.connect(_surface_changed)
	c = main.runtime.contest
	mouse_filter = MOUSE_FILTER_IGNORE
	add_child(briefing)
	briefing.bind(main)
	add_child(companion)
	companion.bind(self)
	add_child(front)
	front.setup(self)
	# The text sits outside the gun's normal hit radius. Both open the same order.
	add_child(keep_hint)
	keep_hint.hide()
	keep_hint.text = "点王城"
	keep_hint.focus_mode = FOCUS_NONE
	keep_hint.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	for state in ["normal", "hover", "pressed"]:
		keep_hint.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	keep_hint.add_theme_font_size_override("font_size", 19)
	keep_hint.add_theme_constant_override("outline_size", 6)
	keep_hint.add_theme_color_override("font_outline_color", INK)
	keep_hint.add_theme_color_override("font_color", GOLD)
	keep_hint.size = Vector2(72, 30)
	keep_hint.pressed.connect(front._inspect.bind(0))
	get_parent()._court_dock.keep_hint = keep_hint
	add_child(dispatch)
	dispatch.mouse_filter = MOUSE_FILTER_IGNORE
	dispatch.add_theme_constant_override("separation", 10)
	for line in [public_line, pledge, private_line]:
		line.mouse_filter = MOUSE_FILTER_IGNORE
		var tint := Color("#bcd5e9")
		if line == private_line:
			tint = Color("#93edd4")
		elif line == pledge:
			tint = GOLD
		UI.apply_label(line, 15, tint)
		line.add_theme_constant_override("outline_size", 5)
		line.add_theme_color_override("font_outline_color", INK)
		dispatch.add_child(line)
	add_child(brief)
	add_child(gate_alert)
	gate_alert.mouse_filter = MOUSE_FILTER_IGNORE
	gate_alert.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UI.apply_label(gate_alert, 16, Color("#ffcf9b"))
	var background := StyleBoxFlat.new()
	background.bg_color = Color("#341f1bee")
	background.set_corner_radius_all(9)
	background.set_content_margin_all(4)
	gate_alert.add_theme_stylebox_override("normal", background)
	gate_alert.hide()
	brief.mouse_filter = MOUSE_FILTER_IGNORE
	UI.apply_label(brief, 16, GOLD)
	brief.add_theme_constant_override("outline_size", 5)
	brief.add_theme_color_override("font_outline_color", INK)
	for i in 3:
		var marker := Button.new()
		marker.focus_mode = Control.FOCUS_NONE
		UI.apply_button(marker, 15)
		marker.add_theme_stylebox_override("normal", UI.card_style(GOLD))
		marker.tooltip_text = "首炮起集火 %d 秒，16 秒后可再用。待发时再点撤销。九格占五格控制，合围与边境命令优先。" % (c.gate_duration() / 60)
		marker.pressed.connect(c.command.bind(main, Court.FIRST_GATE + i))
		markers.append(marker)
		add_child(marker)
		var gate := Button.new()
		gate.flat = true
		gate.focus_mode = Control.FOCUS_NONE
		gate.self_modulate = Color.TRANSPARENT
		gate.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		gate.tooltip_text = marker.tooltip_text
		gate.pressed.connect(c.command.bind(main, Court.FIRST_GATE + i))
		marker.add_child(gate)
		gatehouses.append(gate)
	add_child(clues)
	UI.apply_button(clues, 16)
	clues.toggle_mode = true
	clues.text = "查看线索"
	clues.toggled.connect(_toggle)
	for index in 2:
		var letter := Button.new()
		UI.apply_button(letter, 14)
		letter.add_theme_constant_override("line_spacing", 0)
		for state in ["normal", "pressed", "hover", "hover_pressed", "disabled"]:
			var style := letter.get_theme_stylebox(state)
			style.content_margin_top = 2
			style.content_margin_bottom = 2
			style.content_margin_left = 5
			style.content_margin_right = 5
		letter.focus_mode = Control.FOCUS_NONE
		letter.pressed.connect(func(): get_parent().field_orders.read_offer(index))
		letter.hide()
		add_child(letter)
		letters.append(letter)
	UI.apply_button(join, 16, true)
	join.focus_mode = Control.FOCUS_NONE
	join.pressed.connect(_join_volley)
	join.hide()
	add_child(join)
	UI.apply_button(load_round, 16, true)
	load_round.focus_mode = Control.FOCUS_NONE
	load_round.text = "抢装 1 发"
	load_round.tooltip_text = "抢装消耗 1 待发，弹珠仓进入冷却。\n等右门可整批装填，但可能错过齐射。"
	load_round.pressed.connect(c.load_one.bind(main))
	load_round.hide()
	add_child(load_round)
	if ActionSkin.enabled():
		ActionSkin.dress(join, ActionSkin.Kind.PRIMARY, ActionSkin.Mark.JOINT)
		ActionSkin.dress(load_round, ActionSkin.Kind.QUIET, ActionSkin.Mark.LOAD)
		for letter in letters:
			ActionSkin.dress(letter, ActionSkin.Kind.LETTER)
	add_child(tactic)
	tactic.visible = c.trained
	UI.apply_button(tactic, 16)
	tactic.pressed.connect(_change_style)
	add_child(help)
	UI.apply_button(help, 17)
	help.text = "?"
	help.tooltip_text = "三步上手 · 查看当前身份的打法\nF6 切换界面材质，设置中可选"
	help.focus_mode = FOCUS_NONE
	help.pressed.connect(_teach)
	# Above both the command panel (2) and the score/banner canvas (3).
	notebook_layer.layer = 4
	add_child(notebook_layer)
	visibility_changed.connect(_sync_notebook)
	shade.color = Color("#060e18cf")
	shade.hide()
	shade.gui_input.connect(_dismiss)
	notebook_layer.add_child(shade)
	notebook_layer.add_child(book)
	book.setup(self)
	_sync_notebook()
	_process(0)


func _change_style() -> void:
	if tactic.is_visible_in_tree() and not tactic.disabled and not main.is_simulation_frozen():
		if main.bounty_active():
			main.court_trial.withdraw()
			return
		c.style = 1 - c.style
		main._confirm_player_action(main.runtime.human_faction, int(FactionAIState.Controller.HUMAN), Court.Build.STYLES[c.style])


func _unhandled_key_input(event: InputEvent) -> void:
	if book.is_visible_in_tree() and event.is_action_pressed("ui_cancel"):
		clues.button_pressed = false
		get_viewport().set_input_as_handled()
		return
	if not (event is InputEventKey and event.pressed and not event.echo and event.keycode in [KEY_F6, KEY_F7]):
		return
	if not is_visible_in_tree() or not is_instance_valid(main) or main.runtime.contest != c:
		return
	if event.keycode == KEY_F6:
		if not _study or not main.runtime.current_layout.has("court_column"):
			return
		main.select_court_surface((glass_mode + 1) % Glass.PLATES.size())
		get_viewport().set_input_as_handled()
		return
	main.runtime.battlefield.toggle_court_art()
	for bullet in main.runtime.bullet_pool.active_bullets:
		bullet.queue_redraw()
	if is_instance_valid(main.runtime.bullet_pool.trail_layer):
		main.runtime.bullet_pool.trail_layer.queue_redraw()
	for gun in main.runtime.turrets.values():
		if is_instance_valid(gun):
			gun.queue_redraw()
	if is_instance_valid(main.player_view):
		main.player_view.queue_redraw()
	get_viewport().set_input_as_handled()


func _surface_changed(mode: int) -> void:
	mode = Glass.resolve(mode, true)
	glass_mode = mode
	if not _study or main.runtime.contest != c or not main.runtime.current_layout.has("court_column"):
		return
	main.board_chassis.refresh_glass(mode)
	main._hud_ref("ui_canvas").set_score_material(mode)
	get_parent().field_orders.set_surface(mode)
	front.refresh(not get_parent().field_orders.card.visible)
	front.queue_redraw()


func _sync_markers(study: bool) -> void:
	if _study == study:
		return
	_study = study
	texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS if study else TEXTURE_FILTER_PARENT_NODE
	# Refit the board only. Rebuilding the whole HUD during a paused F7
	# comparison would refresh live controls against the next simulation tick.
	main._sync_runtime_context(main._runtime_grid_size())
	main._apply_board_transform()
	main.board_chassis.glass_mode = glass_mode
	main._refresh_chassis()
	get_parent().field_orders.set_surface(glass_mode if main._court_dock_active() else Glass.MATTE)
	var canvas = main._hud_ref("ui_canvas")
	if is_instance_valid(canvas):
		canvas.glass_mode = glass_mode
		canvas.layout_scores(main._view_size, main.runtime.current_layout, main.is_mobile_layout)
		main._on_scores_changed(main.current_score_counts)
	briefing.set_study(study, self)
	# F7 can switch the width of the permanent command panel without
	# resizing the window. Only move the existing controls.
	var panel = get_parent()
	var side: Rect2 = main._player_side_panel_rect(main._view_size)
	if (panel._compact or not side.has_area()) and is_instance_valid(panel._command_panel):
		panel.refit(main._view_size)
	elif side.has_area() and is_instance_valid(panel._command_panel):
		panel._command_panel.position = side.position
		panel._command_panel.custom_minimum_size = side.size
		panel._command_panel.size = side.size
	for marker in markers:
		UI.apply_button(marker, 15)
		if not study:
			marker.remove_theme_constant_override("outline_size")
			marker.remove_theme_color_override("font_outline_color")
			marker.add_theme_stylebox_override("normal", UI.card_style(GOLD))
			continue
		marker.add_theme_constant_override("outline_size", 4)
		marker.add_theme_color_override("font_outline_color", INK)
		var style := UI.card_style()
		style.set_border_width_all(0)
		style.set_corner_radius_all(8)
		style.bg_color = Color.TRANSPARENT
		style.content_margin_top = 4
		style.content_margin_bottom = 4
		for state in ["normal", "disabled", "hover", "pressed"]:
			var surface := style.duplicate() as StyleBoxFlat
			if state == "hover" or state == "pressed":
				surface.bg_color = Color(INK, 0.70)
			marker.add_theme_stylebox_override(state, surface)


func _teach() -> void:
	clues.button_pressed = true
	book.select_page(true)


func _toggle(open: bool) -> void:
	if open:
		book.select_page(false)
	shade.visible = open
	book.visible = open
	_sync_notebook()
	# A timed letter can be opened directly from the guide.
	for letter in letters:
		letter.reparent(notebook_layer if open else self, false)
	clues.text = "收起线索" if open else "查看线索"


func _sync_notebook() -> void:
	notebook_layer.visible = is_visible_in_tree() and book.visible


func _dismiss(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		shade.accept_event()
		clues.button_pressed = false


func _news(me: int, tick: int, width: float) -> void:
	var env = c.diplomacy
	var latest := -1
	for f in 7:
		if f != me and env.speaking(f, tick) and (latest < 0 or env.words[f].at > env.words[latest].at):
			latest = f
	public_line.visible = latest >= 0
	if latest >= 0:
		public_line.text = "%s宣言\n%s" % [GameConfig.faction_name(latest), env.statement(latest)]
	if env.speaking(me, tick):
		var left := ceili((env.words[me].at + Envoys.TERM - tick) / 60.0)
		pledge.text = "我方 · %s\n%s %d秒" % [env.statement(me), env.evidence(me), left]
	else:
		pledge.text = "点己炮护驾\n点敌炮讨伐、密约"
	var mail: Dictionary = env.letter(me, me, tick)
	private_line.visible = not mail.is_empty()
	if private_line.visible:
		var partner := GameConfig.faction_name(mail.partner)
		var seconds := ceili(env.remaining(tick) / 60.0)
		var detail := "婉拒密约"
		match mail.status:
			Envoys.AGREED:
				detail = "共攻" + GameConfig.faction_name(mail.foe)
			Envoys.BROKEN: detail = "密约破裂"
			Envoys.FINISHED: detail = "密约结束"
		private_line.text = "密信 %s\n%s %d秒" % [partner, detail, seconds]
		if mail.status == Envoys.AGREED and (mail.proof or not env.breach.is_empty()):
			private_line.text = "共攻%s %d秒\n%s" % [GameConfig.faction_name(mail.foe), seconds, env.contribution()]
	elif env.pact.get("status") == Envoys.AGREED and tick - env.pact.at < Envoys.TERM + 8 * MatchClock.TICKS_PER_SECOND:
		private_line.visible = true
		private_line.text = "密约结束 · %s\n%s" % [GameConfig.faction_name(env.pact.foe), env.contribution(true)]
	for line in [public_line, pledge, private_line]:
		line.add_theme_font_size_override("font_size", 14 if width < 134 else 16)
	dispatch.reset_size()
	dispatch.position = Vector2(10, brief.position.y - dispatch.size.y - 18)
	dispatch.visible = not book.visible


func _gate_warning(me: int) -> void:
	for holder in c.owners:
		if holder <= 0 or c.owners.count(holder) < 2:
			continue
		# Never consult a rival's role. Losing a single gate can change the verdict.
		if holder == me:
			if c.roles[me] != Court.CLAIMANT:
				break
			gate_alert.text = "已控两门 · 守住并存活至破城即可独胜"
		else:
			gate_alert.text = "%s控两门 · 若是野心家，破城可独胜" % GameConfig.faction_name(holder)
		gate_alert.reset_size()
		var board: Rect2 = main._board_screen_rect()
		var y := board.position.y + 4
		if main.runtime.current_layout.has("court_column"):
			y = maxf(y, 94)
			for turret in main.runtime.turrets.values():
				if is_instance_valid(turret) and not turret.is_destroyed:
					var pos: Vector2 = turret.get_global_transform_with_canvas().origin
					if absf(pos.x - board.get_center().x) < gate_alert.size.x / 2 + 28 and pos.y < board.get_center().y - 80:
						y = maxf(y, pos.y + 38)
		var banner = main._hud_ref("opening_banner")
		if is_instance_valid(banner) and banner.get_child_count() >= 2:
			var sub: Control = banner.get_child(1)
			if sub.position.y < y + 64:
				y = maxf(y, sub.get_rect().end.y + 4)
		gate_alert.position = Vector2(board.get_center().x - gate_alert.size.x / 2, y).round()
		gate_alert.show()
		return
	gate_alert.hide()


func _join_volley() -> void:
	var p: Dictionary = c.diplomacy.pact
	if p.get("status") == Envoys.AGREED and c.diplomacy.remaining(main.match_tick) > 0 and c.pending == Court.NONE:
		c.command(main, p.foe)


func _show_letters(tick: int, docked: bool, inspecting: bool, orders) -> void:
	var seconds := ceili(c.offers.left(tick) / 60.0)
	# The HUD is created before diplomacy when continuing a saved battle.
	var display: bool = orders.visible and seconds > 0 and main.runtime.diplomacy != null and (docked or not book.visible) and (not inspecting or orders.terms_shown.has("sent"))
	var x: float = clues.position.x if docked else main._view_size.x - 182.0
	var w := clues.size.x if docked else 172.0
	var y := clues.position.y - 98.0 if docked else 154.0
	var p: Dictionary = c.diplomacy.pact
	var me: int = main.runtime.human_faction
	join.visible = c.ai_level == Court.STRATEGIC and not inspecting and not book.visible and main.runtime.diplomacy != null \
		and p.get("status") == Envoys.AGREED and c.pending == Court.NONE and c.ready(main, me) \
		and c.diplomacy.remaining(tick) > Court.Volley.delay(c, p.partner, p.foe, tick) + 60
	if join.visible:
		join.text = "发起合击" if join.icon != null else "发起合击  ▶"
		join.tooltip_text = "点此共攻%s，最快 %d 秒开火。缺弹最多再等 5 秒。" % [GameConfig.faction_name(p.foe), ceili(Court.Volley.delay(c, p.partner, p.foe, tick) / 60.0)]
		if p.foe != 0:
			join.tooltip_text += "\n首轮穿境，命中后队友可追击一发。城墙仍会挡炮。"
		join.position = Vector2(x, y + 49)
		join.size = Vector2(w, 40)
	load_round.visible = not display and not inspecting and not book.visible and main.runtime.diplomacy != null and c.can_load_one(main)
	if load_round.visible:
		load_round.position = Vector2(x, y + 49)
		load_round.size = Vector2(w, 40)
	for index in 2:
		var b := letters[index]
		b.visible = display and index < c.offers.bids.size()
		if not b.visible:
			continue
		var bid: Array = c.offers.bids[index]
		var q: Dictionary = c.offers.quote(c, main, index)
		b.disabled = q.is_empty()
		if b.has_node("CommandFeedback") and (b.icon != null) != (w >= 152):
			ActionSkin.mark(b, ActionSkin.Mark.MAIL if w >= 152 else -1, 18)
		var action := "攻城" if bid[1] == 0 else "护驾"
		var price := "并肩出战"
		if bid[2] > 0:
			price = "获%d火力" % bid[2]
		elif q.get("gate", -1) >= 0:
			price = "让出" + Court.GATES[q.gate]
		elif q.get("aid", 0) > 0:
			price = "付 %d 储备" % q.aid
		b.text = "%s来信 %d秒\n%s · %s" % [GameConfig.faction_name(bid[0]), seconds, action, price if not b.disabled else "已失效"]
		b.add_theme_color_override("font_color", Color("#ffbb92") if bid[1] == 0 else Color("#94e8d6"))
		b.position = Vector2(x, y + (52 if docked else 50) * index - 8)
		b.size = Vector2(w, 44)
		b.modulate.a = 0.65 if book.visible and not b.is_hovered() else 1.0


func _process(delta: float) -> void:
	if not is_instance_valid(main) or not is_instance_valid(c) or main.runtime.contest != c or main.is_game_over:
		companion.clear_display()
		hide()
		return
	# The inspection card can dock on either side. Give it input priority
	# over the notebook and the floating gate buttons while choosing a target.
	var orders = get_parent().field_orders
	var detail: bool = get_parent()._faction_popup.visible
	var inspecting: bool = detail or orders.card.visible or orders.hint.visible
	z_index = -1 if inspecting else 0
	_sync_markers(main.runtime.battlefield.court_art_enabled())
	if _study and main.battle_fx_enabled and main.board_chassis is BoardChassis:
		main.board_chassis.set_tide_tick(main.match_tick)
	if not _wakes.is_empty() and (not _study or not main.battle_fx_enabled or ArtStyle.low_effect()):
		_wakes.clear()
	brief.visible = not inspecting and not _study
	clues.visible = not inspecting and main.first_siege == null
	if inspecting:
		clues.button_pressed = false
	var rt = main.runtime
	var me: int = rt.human_faction
	var age: int = main.match_tick - c.times[me]
	var status := "点门楼或敌炮"
	_gate_warning(me)
	if not main._diplomacy_faction_alive(me):
		status = "观战 · 等待终局"
	elif rt.turrets[me].is_destroyed:
		status = "主炮已毁"
	elif c.volley.launch >= 0:
		var left: int = c.volley.launch - main.match_tick
		status = "列阵中 · %d秒" % ceili(left / 60.0) if left > 0 else "等候装填"
	elif c.pending != Court.NONE:
		status = "待发·" + c.target_label(c.pending)
	elif c.focusing(rt, me, main.match_tick):
		status = "%s %d秒" % [c.clue(me), ceili((c.player_duration(me) - age) / 60.0)]
	elif not c.rush.is_empty():
		status = "落后 · 连占两圈" if c.below_average(rt.battlefield, rt.turret_roster.live_factions(), me) else "抢地 · 连占一圈"
	elif age < c.player_duration(me) and c.targets[me] in range(1, 7) and not main._diplomacy_faction_alive(c.targets[me]):
		status = "点灰地 · 连占"
	elif age < Court.RESET:
		status = "集火冷却 %d秒" % ceili((Court.RESET - age) / 60.0)
	var width := 166.0
	var own: Rect2 = rt.current_layout.get("court_cabinets", {}).get(me, Rect2())
	for rect in main._chamber_screen_rects():
		if rect == own:
			continue
		width = minf(width, rect.position.x - 18.0)
	brief.add_theme_font_size_override("font_size", 15 if width < 140 else 17)
	brief.position = Vector2(10, main._view_size.y - 222)
	var mission: String = "双门坚守" if main.court_trial != null else c.mission(me)
	if main.bounty_active():
		mission = "赏金 %d / 32" % main.court_trial.total()
	brief.text = "%s  ·  %d 门\n%s\n%s" % [c.roles[me], c.owners.count(me), mission, status]
	var column: Rect2 = rt.current_layout.get("court_column", Rect2())
	var docked := _study and column.has_area()
	help.visible = docked and not inspecting and column.size.x >= 132 and main.first_siege == null
	if help.visible:
		help.size = Vector2(32, 34)
		help.position = Vector2(column.end.x - help.size.x - 10, column.position.y + 15)
	front.refresh(docked and not inspecting and orders.visible)
	# Resizing can fit or remove the column without an F7 toggle.
	if is_instance_valid(main.audio_manager):
		main.audio_manager.court_mix = docked
	if not inspecting or docked:
		_news(me, main.match_tick, width)
	else:
		dispatch.hide()
	briefing.visible = docked or (_study and not inspecting and not book.visible)
	if _study:
		dispatch.hide()
	clues.tooltip_text = "战场线索与三步上手"
	clues.position = brief.position + Vector2(0, 90)
	clues.size = Vector2(maxf(102, width), 38)
	if docked:
		briefing.position = column.position
		var inset := 11 if column.size.x < 158 else 15
		clues.position = Vector2(column.position.x + inset, column.end.y - 49)
		clues.size = Vector2(column.size.x - inset * 2, 36)
	_show_letters(main.match_tick, docked, inspecting, orders)
	var pact: Dictionary = c.diplomacy.pact
	if join.visible:
		status = "最快 %d 秒开火" % ceili(Court.Volley.delay(c, pact.partner, pact.foe, main.match_tick) / 60.0)
	elif load_round.visible:
		status = "耗1待发 · 仓冷却"
	elif main.runtime.diplomacy != null and pact.get("status") == Envoys.AGREED and c.diplomacy.remaining(main.match_tick) > 0:
		if c.pending == pact.foe and not c.volley.armed(rt, me):
			status = "点己炮解除蓄火" if rt.fire_system.is_stockpiling(me) else "等弹珠落右门"
			if c.volley.launch >= 0 and not c.volley.armed(rt, pact.partner) and not rt.fire_system.is_stockpiling(me):
				status = "双方等待装弹"
		elif c.pending == Court.NONE and age < Court.RESET and not c._attacking(me, pact.foe, main.match_tick):
			var ready_at: int = main.match_tick + Court.RESET - age
			if c.diplomacy.remaining(ready_at) > Court.Volley.delay(c, pact.partner, pact.foe, ready_at) + 60:
				status = "%d秒后可合击" % ceili((Court.RESET - age) / 60.0)
	if docked:
		briefing.update_column(self, column.size, me, status)
	elif briefing.visible:
		briefing.update_info(self, width, c.roles[me], c.owners.count(me), mission, status)
		briefing.position = clues.position - Vector2(0, briefing.size.y)
	companion.update(self, not _study or main.first_siege != null or inspecting or book.visible, delta)
	if c.trained:
		tactic.visible = clues.visible
		tactic.disabled = rt.turrets[me].is_destroyed or main.is_simulation_frozen()
		clues.text = "线索"
		var row_width := clues.size.x
		var icon_ok := _study and row_width >= 150
		if icon_ok != (clues.icon != null):
			briefing._button(clues, 7, icon_ok)
		clues.size.x = floorf((row_width - 8) * (0.50 if row_width < 150 else 0.47))
		tactic.position = clues.position + Vector2(clues.size.x + 8, 0)
		tactic.size = Vector2(row_width - clues.size.x - 8, clues.size.y)
		tactic.text = Court.Build.STYLES[c.style] + (" ⇄" if row_width >= 145 else "")
		tactic.tooltip_text = "点击切换攻门射法，下一发起生效。\n铺射抢空门，夺格优先打敌方占格。\n本局专长 · " + Court.Build.title(rt.formal_config.training)
		var combo := Court.Build.combo(rt.formal_config.training)
		if not combo.is_empty():
			tactic.tooltip_text += "\n" + combo
		if main.bounty_active():
			var raid = main.court_trial
			tactic.disabled = main.is_simulation_frozen() or not raid.can_leave()
			tactic.text = "撤离" if raid.leaving < 0 else "撤·%d秒" % ceili(float(raid.leaving + raid.ESCAPE - raid.elapsed) / 60)
			tactic.tooltip_text = "32 金可撤离，封箱后再等 4 秒。受伤达 15 点即失败。"
			if not tactic.has_meta("bounty"):
				tactic.set_meta("bounty", true)
				var face := UI.card_style(GOLD)
				face.bg_color = GOLD
				tactic.add_theme_stylebox_override("normal", face)
				tactic.add_theme_color_override("font_color", INK)
	if book.visible:
		shade.size = main._view_size
		book.refresh(me, main.match_tick)
		book.reset_size()
		book.position = ((shade.size - book.size) * 0.5).round()
	var field = rt.battlefield
	var xf: Transform2D = get_global_transform_with_canvas().affine_inverse() * field.get_global_transform_with_canvas()
	for i in 3:
		var p: Vector2 = xf * (Rect2(MapRules.COURT_GATES[i]).get_center() * field.cell_size)
		var marker: Button = markers[i]
		var f: int = c.owners[i]
		if _gate_owner[i] != f:
			# Use the match clock so pausing and F7 don't replay a capture.
			if _gate_owner[i] != -2 and f >= 0:
				_taken_at[i] = main.match_tick
			_gate_owner[i] = f
		var mine := 0 if c.progress[i].is_empty() else int(c.progress[i][me])
		var value: String = GameConfig.faction_name(f) if f >= 0 else ("我%d/5" % mine if mine else "中立")
		marker.disabled = inspecting or not c.ready(main, me)
		marker.mouse_filter = MOUSE_FILTER_IGNORE if inspecting else MOUSE_FILTER_STOP
		marker.text = Court.GATES[i] + " " + value
		var retake: int = c.retake_left(i, main.match_tick)
		if retake > 0:
			marker.text = "%s 反攻%d秒" % [Court.GATES[i], retake]
		if c.pending == Court.FIRST_GATE + i:
			marker.text += " · 撤销"
		var tint: Color = (Color("#eef3f5") if _study else GOLD) if f < 0 else GameConfig.faction_color(f).lightened(0.48)
		if retake > 0:
			tint = Color("#ffce93")
		marker.add_theme_color_override("font_color", tint)
		marker.add_theme_color_override("font_disabled_color", tint)
		marker.reset_size()
		var side := 3.0 * float(field.cell_size) * xf.x.length()
		var offset: float = CourtArt.gate_label_offset(side) if _study else 2 * field.cell_size
		var label := Rect2((p - Vector2(marker.size.x * 0.5, marker.size.y + offset)).round(), marker.size)
		marker.position = CourtArt.clear_towers(label, xf, field.cell_size) if _study else label.position
		var gate := gatehouses[i]
		gate.visible = _study
		gate.disabled = marker.disabled
		gate.mouse_filter = marker.mouse_filter
		if _study:
			var sprite := CourtArt.gate_sprite(p, side)
			# Ignore transparent margins of the atlas and leave the grid to the field.
			gate.position = sprite.position + sprite.size * Vector2(0.02, 0.16) - marker.position
			gate.size = sprite.size * Vector2(0.96, 0.68)
		marker.visible = not book.visible and not detail and not orders.hint.visible and (not inspecting or not marker.get_global_rect().intersects(orders.card.get_global_rect()))
	var keep = rt.turrets[0]
	keep_hint.visible = front.visible and not inspecting and not book.visible and briefing.highlights_keep() \
			and c.ready(main, me) and is_instance_valid(keep) and not keep.is_destroyed and keep.health * 4 > keep.max_health
	if keep_hint.visible:
		keep_point = get_global_transform_with_canvas().affine_inverse() * keep.get_global_transform_with_canvas().origin
		keep_hint.position = (keep_point - Vector2(0, 46) - keep_hint.size * 0.5).round()
	queue_redraw()


func _draw_rounds(rt, siege, xf: Transform2D, tick: int) -> void:
	# Resolve only on launch or deflection. Pool slots can be reused immediately.
	var ids: Array = siege.state.rounds + siege.state.follow
	if ids != _round_ids:
		_round_ids = ids
		for serial in _wakes.keys():
			if serial not in ids:
				_wakes.erase(serial)
		_rounds.clear()
		for shell in rt.bullet_pool.active_bullets:
			if shell.spawn_serial in ids:
				_rounds.append(shell)
	for shell in _rounds:
		if not is_instance_valid(shell) or not shell.is_active or not siege.pierces(shell.faction_id, shell.spawn_serial, tick):
			continue
		var position_local: Vector2 = rt.battlefield.to_local(shell.global_position)
		if _study:
			var wake := _sample_wake(shell.spawn_serial, tick, position_local)
			_draw_wake(wake, position_local, xf, tick, shell.faction_id, shell.faction_id == rt.human_faction)
			continue
		var tip: Vector2 = xf * position_local
		var dir := xf.basis_xform(shell.direction).normalized()
		var tint := GameConfig.faction_color(shell.faction_id).lightened(0.32)
		draw_line(tip - dir * 28, tip, Color(INK, 0.85), 7, true)
		draw_line(tip - dir * 27, tip, tint, 4, true)
		draw_line(tip - dir * 13, tip, Color.WHITE, 2, true)
		draw_circle(tip, 6, INK, true, -1, true)
		draw_circle(tip, 4.5, tint, true, -1, true)
		draw_circle(tip, 2.5, Color.WHITE, true, -1, true)


func _sample_wake(serial: int, tick: int, point: Vector2) -> Array:
	if not _wakes.has(serial):
		_wakes[serial] = []
	var samples: Array = _wakes[serial]
	while not samples.is_empty() and tick - samples.front().at > WAKE_TICKS:
		samples.pop_front()
	if samples.is_empty() or tick - samples.back().at >= 2:
		samples.append({"at": tick, "point": point})
	return samples


func _draw_wake(samples: Array, point: Vector2, xf: Transform2D, tick: int, faction: int, mine: bool) -> void:
	var tint := GameConfig.faction_color(faction)
	var tip := xf * point
	var scale_px := clampf(xf.x.length(), 0.94, 1.45)
	var last := tip
	# Draw back along observed motion only. A fresh round has no tail.
	for i in range(samples.size() - 1, -1, -1):
		var sample: Dictionary = samples[i]
		var q: Vector2 = xf * Vector2(sample.point)
		if q.distance_squared_to(last) < 0.01:
			continue
		var strength := 1.0 - float(tick - sample.at) / WAKE_TICKS
		var width := scale_px * (1.0 + 5.0 * strength)
		draw_line(last, q, Color(INK, 0.86 * strength), width + 2.6 * scale_px, true)
		draw_line(last, q, Color(tint, 0.94 * sqrt(strength)), width, true)
		if strength > 0.38:
			draw_line(last, q, Color(Color.WHITE, strength * strength), width * 0.44, true)
		last = q
	# A diamond marks the player's shell even when both colours are similar.
	var r := scale_px * 6.0
	draw_circle(tip, r * 1.95, Color(tint, 0.21), true, -1, true)
	if mine:
		var shape := PackedVector2Array([tip + Vector2.UP * r * 1.38, tip + Vector2.RIGHT * r * 1.38,
			tip + Vector2.DOWN * r * 1.38, tip + Vector2.LEFT * r * 1.38])
		draw_colored_polygon(shape, INK)
	else:
		draw_circle(tip, r * 1.11, INK, true, -1, true)
	draw_circle(tip, r * 0.8, tint, true, -1, true)
	draw_circle(tip, r * 0.48, Color.WHITE, true, -1, true)


func _outline_wall(field, xf: Transform2D, wall: int, tint: Color) -> void:
	var rect: Rect2 = field.fortress.wall_rect(wall)
	if field.court_art_enabled() and not field.fortress.is_wall_active(wall):
		# Only the two jambs remain. A full outline reads as another solid
		# wall and masks the follow-up round crossing the opening.
		var axis := Vector2.RIGHT if rect.size.x > rect.size.y else Vector2.DOWN
		var along := axis * maxf(rect.size.x, rect.size.y) * 0.48
		var across := axis.orthogonal() * minf(rect.size.x, rect.size.y) * 0.56
		for side in [-1, 1]:
			var tip: Vector2 = rect.get_center() + along * side
			var mark := PackedVector2Array([xf * (tip - across), xf * (tip - axis * 3.0 * side), xf * (tip + across)])
			draw_polyline(mark, INK, 5, true)
			draw_polyline(mark, tint, 2.6, true)
		return
	var path := PackedVector2Array()
	for corner in [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN, Vector2.ZERO]:
		path.append(xf * (rect.position + rect.size * corner))
	draw_polyline(path, INK, 5, true)
	draw_polyline(path, tint, 2.5, true)


func _impact_ring(point: Vector2, radius: float, age: int, tint: Color) -> void:
	if age < 0 or age >= 30:
		return
	var fade := 1.0 - age / 30.0
	var expand := 1.0 - fade * fade * fade
	var r := radius + expand * 27
	draw_arc(point, r, 0, TAU, 40, Color(tint, fade), 1 + fade * 4, true)
	for i in 12:
		var dir := Vector2.RIGHT.rotated(i * TAU / 12 + 0.12)
		var tip := point + dir * (r + (16 + 9 * (i % 3)) * expand)
		draw_line(tip - dir * (12 * fade), tip, Color(tint.lerp(Color.WHITE, fade), fade), 3 * fade, true)


func _draw_volley() -> void:
	var v = c.volley
	var tick: int = main.match_tick
	var p: Dictionary = c.diplomacy.pact
	if p.get("status") != Envoys.AGREED or c.diplomacy.remaining(tick) == 0 or book.visible:
		return
	var aiming: bool = v.launch >= 0
	var strike_age: int = tick - c.diplomacy.last_hit
	var strike: bool = c.diplomacy.last_hit >= 0 and strike_age < 54
	var hit: bool = v.confirmed >= 0 and tick - v.confirmed < 84
	var paired: bool = hit or (v.paired >= 0 and tick - v.paired < 84)
	var gains: bool = v.paired >= 0 and tick - v.paired < 220 and not v.captures.is_empty()
	var siege = c.siege
	var active: bool = p.foe == 0 and siege.state.get("stamp") == p.at
	var raid: bool = p.foe != 0 and siege.state.get("stamp") == p.at and siege.state.paired >= 0
	var flight: bool = _study and active and siege.state.paired >= 0 and (
		tick <= siege.state.paired + siege.FLIGHT or
		(siege.state.opened >= 0 and tick <= siege.state.opened + siege.PURSUIT + siege.FLIGHT))
	if flight and main.battle_fx_enabled and not ArtStyle.low_effect():
		var board = main.runtime.battlefield
		_draw_rounds(main.runtime, siege, get_global_transform_with_canvas().affine_inverse() * board.get_global_transform_with_canvas(), tick)
	var tracking: bool = raid and (tick <= siege.state.paired + siege.FLIGHT or (siege.state.hit >= 0 and tick <= siege.state.hit + siege.PURSUIT + siege.FLIGHT))
	var chase: int = siege.remaining(tick) if active else 0
	var impact: bool = active and siege.state.hit >= 0 and tick - siege.state.hit < 75
	var core: bool = active and siege.core_at >= 0 and tick - siege.core_at < 105
	var piercing: bool = active and siege.state.paired >= 0 and tick - siege.state.paired <= 120
	var split_fire: bool = v.signature == p.at and v.paired < 0 and v.released >= 0 and tick - v.released < 150 and not v.release_shortage.is_empty()
	if not tracking and not strike and not aiming and not split_fire and not (chase or impact or piercing or core) and (v.signature != p.at or (not gains and not paired and (v.released < 0 or tick - v.released > 60))):
		return
	var rt = main.runtime
	var gun = rt.turrets[p.foe]
	if gun.is_destroyed:
		gun = rt.turret_roster.next_live_turret(p.foe)
	if not is_instance_valid(gun):
		return
	var inv := get_global_transform_with_canvas().affine_inverse()
	var center: Vector2 = inv * gun.get_global_transform_with_canvas().origin
	if strike and not aiming and c.diplomacy.hit_point.is_finite():
		center = inv * rt.battlefield.get_global_transform_with_canvas() * c.diplomacy.hit_point
	var aim_center := center
	var left: int = v.launch - tick
	var low: bool = not main.battle_fx_enabled or ArtStyle.low_effect()
	var charge := clampf(1.0 - left / float(Court.Volley.AIM), 0.0, 1.0)
	var pulse := clampf((tick - (v.confirmed if hit else v.paired)) / 36.0, 0.0, 1.0) if paired else 0.0
	var radius := clampf(gun.get_global_transform_with_canvas().get_scale().x * 28, 24, 42)
	var label := "双方命中" if hit and not active else ("合击！" if paired else "齐射窗口")
	if gains:
		var board = rt.battlefield
		var xf: Transform2D = inv * board.get_global_transform_with_canvas()
		for cell in v.captures:
			var mark: Dictionary = v.captures[cell]
			var t := clampf((tick - mark.at) / 42.0, 0, 1)
			if low or t >= 1.0:
				continue
			var spot: Vector2 = xf * ((Vector2(cell) + Vector2.ONE * 0.5) * board.cell_size)
			var hue := GameConfig.faction_color(mark.side).lightened(0.45)
			draw_arc(spot, 5 + 12 * t, 0, TAU, 20, Color(hue, 1 - t), 2.4, true)
		if not hit:
			label = "合击 · 夺%d格" % v.captures.size()
	if p.foe == 0 and c.ai_level == Court.STRATEGIC:
		var wall: int = siege.state.gap if chase else (siege.state.wall if impact else siege.focus)
		var field = rt.battlefield
		var xf: Transform2D = inv * field.get_global_transform_with_canvas()
		var blocked := 0
		var second: bool = chase > 0 and siege.follow_hit >= 0 and tick - siege.follow_hit < 75
		if chase and not core and not second and field.fortress != null:
			var origin: Vector2 = field.to_local(rt.turrets[rt.human_faction].global_position)
			var ray: Vector2 = field.to_local(gun.global_position) - origin
			blocked = field.fortress.first_contact(origin, ray).get("wall_id", 0)
		if wall > 0 and field.fortress != null and (chase or impact or piercing or aiming):
			_outline_wall(field, xf, wall, Color("#96f4de") if chase else GOLD)
			if not chase:
				aim_center = xf * field.fortress.wall_rect(wall).get_center()
		if active and not low:
			for broken in siege.broken_walls:
				var mark: Array = siege.broken_walls[broken]
				var elapsed: int = tick - mark[0]
				if elapsed < 42:
					var tint := GameConfig.faction_color(mark[1]).lightened(0.42)
					var spot: Vector2 = xf * field.fortress.wall_rect(broken).get_center()
					_impact_ring(spot, 8, elapsed, GOLD if broken == wall else tint)
					if broken != wall:
						_outline_wall(field, xf, broken, tint)
		if second:
			blocked = siege.follow_wall
		if blocked > 0:
			_outline_wall(field, xf, blocked, Color("#ff9065") if field.fortress.is_wall_active(blocked) else Color("#96f4de"))
		if chase and not core and field.fortress != null and v.armed(rt, p.partner):
			var ally: Vector2 = field.to_local(rt.turrets[p.partner].global_position)
			var path: Vector2 = field.to_local(gun.global_position) - ally
			var obstruction: int = field.fortress.first_contact(ally, path).get("wall_id", 0)
			if obstruction > 0 and obstruction != blocked and obstruction != wall:
				_outline_wall(field, xf, obstruction, GameConfig.faction_color(p.partner).lightened(0.32))
		if not _study and active and siege.state.paired >= 0 and not low:
			_draw_rounds(rt, siege, xf, tick)
		if core:
			var attacker := "我方" if siege.core_side == rt.human_faction else GameConfig.faction_name(siege.core_side)
			if siege.core_sides.size() == 2:
				label = "双方命中 · 王城 −%d" % siege.core_total
			elif siege.opener >= 0 and siege.opener != siege.core_side:
				var breaker := "我方" if siege.opener == rt.human_faction else GameConfig.faction_name(siege.opener)
				label = "%s破墙 · %s命中 −%d" % [breaker, attacker, siege.core_total]
			else:
				label = "%s · 王城 −%d" % [attacker, siege.core_total]
		elif chase:
			label = "破墙 · 追击 %d秒" % ceili(chase / 60.0)
			if siege.broken_walls.size() >= 2 and tick - siege.state.hit < 75:
				label = "连破 %d 面墙！" % siege.broken_walls.size()
			elif second:
				label = "追击 · 再破一墙" if field.fortress.wall_hp(blocked) == 0 else "追击 · 墙余%d" % field.fortress.wall_hp(blocked)
			elif siege.bonus_at == siege.state.opened and tick - siege.bonus_at < 38:
				label = "合力破甲！"
			elif blocked > 0:
				label = "前方有墙 · %d秒" % ceili(chase / 60.0)
		elif impact:
			label = "城墙耐久 %d" % field.fortress.wall_hp(wall)
		elif piercing:
			label = "合击 · 穿透"
	if split_fire:
		label = v.release_shortage + " · 各自开火"
	if tracking and not aiming:
		var field = rt.battlefield
		var xf: Transform2D = inv * field.get_global_transform_with_canvas()
		if not low:
			_draw_rounds(rt, siege, xf, tick)
		var next: int = p.partner if siege.state.side == rt.human_faction else rt.human_faction
		if siege.blocked_at >= 0 and tick - siege.blocked_at < 60 and field.fortress != null:
			_outline_wall(field, xf, siege.blocked_wall, Color("#ff9065"))
			label = "炮弹被城墙拦截"
		elif siege.can_relay(next, tick):
			var runner := "我方" if next == rt.human_faction else GameConfig.faction_name(next)
			label = "%s可追击  %d秒" % [runner, ceili((siege.state.hit + siege.PURSUIT - tick) / 60.0)]
		elif siege.state.hit < 0 and paired:
			label = "合击 · 穿境"
		elif not strike and not hit and not gains:
			return
	if strike and not aiming:
		if not low:
			_impact_ring(center, radius, strike_age, GameConfig.faction_color(c.diplomacy.hitter).lightened(0.45))
		if not core:
			var who := "我方" if c.diplomacy.hitter == rt.human_faction else GameConfig.faction_name(c.diplomacy.hitter)
			label = "%s命中  −%d" % [who, c.diplomacy.last_loss]
			if hit and c.diplomacy.exact:
				label = "双方命中  −%d" % (c.diplomacy.losses[0] + c.diplomacy.losses[1])
		if c.diplomacy.streak >= 2:
			label = "%d 连击  ·  −%d" % [c.diplomacy.streak, c.diplomacy.streak_loss]
		if raid and siege.relay_at == c.diplomacy.last_hit:
			label = "接力命中！  −%d" % c.diplomacy.last_loss
	if aiming:
		label = "合击倒计时  %d" % ceili(left / 60.0) if left > 0 else "等待装填"
		if left <= 0:
			var who: int = rt.human_faction if not v.armed(rt, rt.human_faction) else p.partner
			label = "等" + GameConfig.faction_name(who) + "装填"
			if who == rt.human_faction and load_round.visible:
				label = "缺弹  ·  抢装或等右门"
	var sides := [rt.human_faction, p.partner]
	for index in 2:
		var side: int = sides[index]
		var source: Vector2 = inv * rt.turrets[side].get_global_transform_with_canvas().origin
		var ray := source.direction_to(aim_center)
		var tint := GameConfig.faction_color(side).lightened(0.38)
		var angle := PI * index + 0.10
		draw_arc(center, radius, angle, angle + PI - 0.20, 32, INK, 6, true)
		draw_arc(center, radius, angle, angle + PI - 0.20, 32, tint, 3, true)
		if low or split_fire or chase or impact or (not paired and not aiming and (gains or piercing or tracking or strike)) or left > Court.Volley.AIM or (paired and pulse >= 1.0) or source.distance_to(aim_center) < 2 * radius + 12:
			continue
		# The trajectory takes over at launch. A simulated leading streak
		# would reach the wall before the actual shells.
		if _study and paired and (active or raid):
			continue
		var start := source + ray * radius
		var end := aim_center - ray * (radius if center == aim_center else 7.0)
		var alpha := (1.0 - pulse) if paired else (0.42 + 0.5 * charge)
		draw_line(start, end, Color(INK, alpha * 0.74), 5.0, true)
		if paired:
			draw_line(start, end, Color(tint, alpha), 3, true)
			var lead := minf(1, pulse * 1.7)
			draw_line(start.lerp(end, maxf(0, lead - 0.25)), start.lerp(end, lead), Color(Color.WHITE, alpha), 4.5, true)
		else:
			draw_dashed_line(start, end, Color(tint, alpha), 2.5, 8, true)
		var pos := start.lerp(end, fposmod(tick / 48.0, 1.0))
		for signum in [-1, 1]:
			draw_line(pos - ray.rotated(signum * 0.55) * 10, pos, Color(tint, alpha), 3, true)
		if paired:
			draw_arc(source, radius + pulse * 21, 0, TAU, 36, Color(tint, alpha), 4, true)
			if hit:
				draw_arc(center, radius + pulse * 36, angle, angle + PI - 0.2, 30, Color(tint, alpha), 5, true)
	var anchor := center + Vector2(0, radius + 28 if center.y < 174 else -radius - 25)
	if p.foe == 0:
		anchor.y -= 55
	var font := ThemeDB.fallback_font
	var px := 22 if core or strike else (24 if paired and not chase else 19)
	if strike and not low and not aiming:
		px += maxi(0, 6 - strike_age / 2)
		anchor.y -= minf(10, strike_age * 0.35)
	var width := ceilf(font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x) + 6
	var at := (anchor - Vector2(width * 0.5, 0)).round()
	draw_string_outline(font, at, label, HORIZONTAL_ALIGNMENT_CENTER, width, px, 6, INK)
	draw_string(font, at, label, HORIZONTAL_ALIGNMENT_CENTER, width, px, GOLD if paired or core or strike else Color.WHITE)


func _capture_pulse(i: int) -> float:
	var age := float(main.match_tick - _taken_at[i]) / MatchClock.TICKS_PER_SECOND
	if c.owners[i] < 0 or age < 0.0 or age >= 0.55 or not main.battle_fx_enabled or ArtStyle.low_effect():
		return 0.0
	return 1.0 - age / 0.55


func _draw() -> void:
	if not is_instance_valid(c):
		return
	var field = main.runtime.battlefield
	var xf: Transform2D = get_global_transform_with_canvas().affine_inverse() * field.get_global_transform_with_canvas()
	for i in 3:
		var path := PackedVector2Array()
		for corner in [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN, Vector2.ZERO]:
			path.append(xf * ((Vector2(MapRules.COURT_GATES[i].position) + corner * 3.0) * field.cell_size))
		if _study:
			var gate := gatehouses[i]
			var hover: bool = gate.is_visible_in_tree() and not gate.disabled and (gate.is_hovered() or markers[i].is_hovered())
			CourtArt.draw_gate(self, path, c.owners[i], _capture_pulse(i), hover)
			continue
		draw_polyline(path, INK, 5, true)
		draw_polyline(path, GOLD if c.owners[i] < 0 else GameConfig.faction_color(c.owners[i]).lightened(0.4), 2, true)
	var pos: Vector2 = xf * (Vector2.ONE * 36 * field.cell_size) + Vector2(0, -34)
	if main.is_game_over:
		return
	var keep = main.runtime.turret_roster.entity(1)
	if is_instance_valid(keep) and keep.health > 0 and keep.health * 4 <= keep.max_health:
		var center := pos + Vector2(0, 34)
		var strength := 0.9 if ArtStyle.low_effect() or not main.battle_fx_enabled else 0.75 + 0.25 * sin(main.match_tick * 0.11)
		for i in 4:
			var a := PI * 0.5 * i + 0.23
			draw_arc(center, 31, a, a + 1.1, 12, INK, 5, true)
			draw_arc(center, 31, a, a + 1.1, 12, Color("#ff6949", strength), 3, true)
		var text := "王城危急 · %d" % keep.health
		var at := center + Vector2(-75, -52)
		draw_string_outline(ThemeDB.fallback_font, at, text, HORIZONTAL_ALIGNMENT_CENTER, 150, 18, 5, INK)
		draw_string(ThemeDB.fallback_font, at, text, HORIZONTAL_ALIGNMENT_CENTER, 150, 18, Color("#ffae82"))
	_draw_volley()
	if _study:
		front.draw_locator(self, xf)
		if keep_hint.visible:
			return
		pos += Vector2(-26, 4)
		draw_string_outline(ThemeDB.fallback_font, pos + Vector2(-9, 6), "王", HORIZONTAL_ALIGNMENT_CENTER, 18, 17, 5, INK)
		draw_string(ThemeDB.fallback_font, pos + Vector2(-9, 6), "王", HORIZONTAL_ALIGNMENT_CENTER, 18, 17, Color.WHITE)
		return
	draw_circle(pos, 14, INK)
	draw_string(ThemeDB.fallback_font, pos + Vector2(-9, 6), "王", HORIZONTAL_ALIGNMENT_CENTER, 18, 17, GOLD)
