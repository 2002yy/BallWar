extends CanvasLayer

# This is a disposable match. Only the clock and the input targets are guided.
# The normal gun, letter, pact, projectile and terrain systems decide the result.
const Court = preload("res://scripts/RoyalCourt.gd")
const UI = preload("res://scripts/ui/NeutralTheme.gd")
const ArtStyle = preload("res://scripts/render/ArtStyle.gd")
const ME := 2
const PARTNER := 1
const SECOND := MatchClock.TICKS_PER_SECOND
enum Step { FOCUS, FIRING, LETTER, READY, VOLLEY, WON, RETRY }

# Let the actual battlefield controls receive the click, including their
# normal release, hover and focus logic. Never forward a synthetic press.
class Guide extends Control:
	var target: Control
	var alternative: Control
	var pause: Button
	var back: Button
	var outline := Panel.new()

	func _has_point(point: Vector2) -> bool:
		for item in [target, alternative, pause, back]:
			if is_instance_valid(item) and item.is_visible_in_tree() and item.get_global_rect().has_point(point):
				return false
		return true

	func mark(button: Control, other: Control = null) -> void:
		target = button
		alternative = other
		outline.visible = is_instance_valid(target) and target.is_visible_in_tree()
		if outline.visible:
			var bounds := target.get_global_rect()
			if alternative != null and alternative.is_visible_in_tree():
				bounds = bounds.merge(alternative.get_global_rect())
			outline.position = bounds.position - Vector2(4, 4)
			outline.size = bounds.size + Vector2(8, 8)


var step := Step.FOCUS
var main
var court
var hud
var orders
var guide := Guide.new()
var ribbon := Panel.new()
var title := Label.new()
var tip := Label.new()
var action := Button.new()
var leave := Button.new()
var _held := false
var _letter := -1
var _read_defence := false
var _read_attack := false
var _captured_at := -1
var _release_tick := -1
var _redirect_until := 0
var _redirect_target: Control
var _redirect_step := Step.FOCUS

const Courier = preload("res://scripts/ui/CourtCourier.gd")
const Mood = Courier.Mood
var portrait := Courier.new()


static func config(slot: int) -> Dictionary:
	var controllers := []
	for side in 7:
		controllers.append(FactionAIState.Controller.HUMAN if side == ME else FactionAIState.Controller.AI)
	var map := MapRules.ROYAL_COURT
	var cfg := FormalMatchConfig.make("command", ME, controllers, Court.personalities(731, 7), 731,
		MapRules.default_grid_size(map), "elimination", 15, ME, FactionAIState.PROFILE_VERSION, slot, false, map)
	cfg.scenario = Court.MODE
	cfg.court_ai = Court.STRATEGIC
	cfg.fire_aggregation_weight = 1
	cfg.opening_volley = true
	return cfg


func setup(battle) -> void:
	main = battle
	court = main.runtime.contest
	var panel = main._player_command_panel
	hud = panel.get_node("Objective")
	orders = panel.field_orders
	panel._top_left_buttons.hide()
	# Keep the normal board geometry while removing inactive controls.
	for bar in [panel._quick_bar, panel._command_panel]:
		if is_instance_valid(bar):
			bar.modulate.a = 0
	# Finance the bidder, never a free pact or a simulated hit.
	if not main.runtime.development.reserve.set_initial_balance(PARTNER, 8):
		step = Step.RETRY
	layer = 105
	process_mode = Node.PROCESS_MODE_ALWAYS
	var canvas = main._hud_ref("ui_canvas")
	canvas.top_panel.hide()
	canvas.settings_button.hide()
	canvas.exit_button.hide()
	canvas.save_exit_button.text = "退出教学"
	var review = canvas.pause_panel.get_node_or_null("WarReviewButton")
	if review != null:
		review.hide()
	guide.pause = canvas.pause_button
	guide.back = orders.dismiss
	add_child(guide)
	guide.gui_input.connect(_redirect)
	guide.add_child(guide.outline)
	guide.outline.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var line := UI.card_style(Color("#87f4d7"))
	line.draw_center = false
	line.set_border_width_all(3)
	guide.outline.add_theme_stylebox_override("panel", line)
	guide.add_child(ribbon)
	UI.apply_panel(ribbon)
	portrait.position = Vector2(10, 3)
	portrait.size = Vector2(60, 60)
	portrait.pivot_offset = portrait.size * 0.5
	for item in [portrait, title, tip, action, leave]:
		ribbon.add_child(item)
	UI.apply_label(title, 19, Color("#9af0dc"))
	UI.apply_label(tip, 16)
	UI.apply_button(action, 16, true)
	UI.apply_button(leave, 15)
	leave.text = "退出教学"
	leave.pressed.connect(main._save_and_exit_to_menu)
	action.pressed.connect(_act)
	_process(0)


func _redirect(event: InputEvent) -> void:
	if (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT) or (event is InputEventScreenTouch and event.pressed):
		_redirect_target = guide.target
		_redirect_step = step
		_redirect_until = Time.get_ticks_msec() + 2400


func _act() -> void:
	if main.first_siege != self or get_tree().paused:
		return
	if step == Step.READY:
		step = Step.VOLLEY
		_release_tick = main.match_tick
	elif step == Step.WON or step == Step.RETRY:
		main._start_first_siege.call_deferred()


func _input(event: InputEvent) -> void:
	if get_tree().paused or main.first_siege != self:
		return
	if event is InputEventKey and event.pressed:
		if event.keycode == KEY_ESCAPE and not event.echo:
			main._toggle_pause()
		get_viewport().set_input_as_handled()


# Called on the boundary after the last complete physics tick. Leave the HUD
# live while holding the board, cabinets and contest together. No time scale
# change, no timers and no global pause that would invalidate a human order.
func waiting(battle) -> bool:
	if battle.get_tree().paused:
		return true
	var tick: int = battle.match_tick
	match step:
		Step.FOCUS:
			if court.pending == Court.FIRST_GATE:
				step = Step.FIRING
		Step.FIRING:
			if tick >= Court.Offers.START:
				step = Step.RETRY
				if court.targets[ME] == Court.FIRST_GATE and court.times[ME] >= 0:
					for i in court.offers.bids.size():
						var q: Dictionary = court.offers.quote(court, battle, i)
						if q.get("partner") == PARTNER and Court.Offers.can_share(q) and court.offers.blocked(court, battle, q, true).is_empty():
							_letter = i
							step = Step.LETTER
							break
		Step.LETTER:
			var pact: Dictionary = court.diplomacy.pact
			if pact.get("status") == Court.Envoys.AGREED and pact.get("partner") == PARTNER and pact.get("foe") == 0 and pact.get("shared", 0) > 0:
				step = Step.READY
			elif court.offers.bids.is_empty():
				step = Step.RETRY
		Step.VOLLEY:
			var shots: Dictionary = court.siege.state
			if shots.get("paired", -1) >= _release_tick and shots.get("opened", -1) >= shots.paired and shots.gap > 0 \
					and not battle.runtime.battlefield.fortress.is_wall_active(shots.gap):
				if tick >= shots.opened + 2 * SECOND:
					step = Step.WON
			elif tick > _release_tick + 20 * SECOND:
				step = Step.RETRY
	var hold := step not in [Step.FIRING, Step.VOLLEY]
	if hold != _held:
		_held = hold
		for node in [battle.board_root, battle.chamber_layer, court]:
			node.process_mode = Node.PROCESS_MODE_DISABLED if hold else Node.PROCESS_MODE_INHERIT
		if hold:
			battle._flush_battle_view()
	return hold


func _process(delta: float) -> void:
	visible = main.first_siege == self and not get_tree().paused
	if not visible:
		return
	var tick: int = main.match_tick
	var mood := Mood.LETTER
	var name_: String = GameConfig.faction_name(PARTNER)
	var target: Control
	var alternative: Control
	action.visible = step in [Step.READY, Step.WON, Step.RETRY]
	action.text = "再练一次"
	match step:
		Step.FOCUS:
			title.text = "1 / 3　阿啾　·　叛军信使"
			tip.text = "队长，点一下框里的「甲门」！我飞过去传集火令！"
			target = hud.markers[0]
			if hud.gatehouses[0].is_visible_in_tree():
				alternative = hud.gatehouses[0]
		Step.FIRING:
			if court.times[ME] < 0:
				mood = Mood.SALUTE
				title.text = "1 / 3　阿啾　·　军令送到！"
				tip.text = "瞧咱们的炮口，装好弹就会自己开火。"
			else:
				var left := ceili((Court.Offers.START - tick) / float(SECOND))
				title.text = "1 / 3　阿啾　·　集火甲门！"
				tip.text = "跟我数，门下九格，染上咱的颜色满五格就能夺门！"
				if court.owners[0] == ME:
					if _captured_at < 0:
						_captured_at = tick
					mood = Mood.CHEER
					title.text = "1 / 3　阿啾　·　甲门到手！　%d 秒后来信" % left
					tip.text = "五格，够啦！队长，看我把咱们的旗子叼上去！"
					if tick - _captured_at >= 4 * SECOND:
						mood = Mood.SWEAT
						tip.text = "别让野心家占两座门！他要是撑到破城，就能独赢啦。"
				else:
					_captured_at = -1
				if left <= 5:
					mood = Mood.LETTER
					title.text = "1 / 3　阿啾　·　还有 %d 秒就能拆信啦" % left
					tip.text = "远处飞来两只信鸽！咱要推翻君主，拆信先看他想打谁。"
		Step.LETTER:
			orders.send.modulate.a = 0.4
			orders.decline_letter.modulate.a = 0.4
			if not orders.card.visible:
				title.text = "2 / 3　阿啾　·　两封急信！　已停表"
				tip.text = "左边这两封信，哪家肯跟咱们一起打王城？"
				if _read_attack:
					title.text = "2 / 3　阿啾　·　回信给谁？　已停表"
					tip.text = "我把%s的信留好啦。想一起攻城，就再点开它！" % name_
				elif _read_defence:
					title.text = "2 / 3　阿啾　·　还有一封！　已停表"
					tip.text = "护驾那封先收好。左边这封写着「攻城」，拆开瞧瞧？"
				target = hud.letters[_letter]
				if court.offers.bids.size() == 2:
					alternative = hud.letters[1 - _letter]
			elif orders.terms_shown.get("index") != _letter:
				_read_defence = true
				mood = Mood.SWEAT
				title.text = "2 / 3　阿啾　·　咦，这封要咱护驾？"
				tip.text = "差点就帮君主守城啦！点「关闭」，再瞧瞧另一封。"
				target = orders.dismiss
			else:
				_read_attack = true
				mood = Mood.SALUTE
				title.text = "2 / 3　阿啾　·　%s也想攻城！　已停表" % name_
				var fire = main.runtime.fire_system
				if fire.available(PARTNER) + fire.emit_accum[PARTNER] == 0:
					tip.text = "我瞄过他们的弹药箱，空的！点「平分火力」匀几发吧。"
				else:
					tip.text = "点「平分火力」，给他们也留几发。两门炮才够劲！"
				target = orders.share_letter
		Step.READY:
			mood = Mood.SALUTE
			title.text = "3 / 3　阿啾　·　结盟 32 秒"
			tip.text = "各拿 %d 火力！点「联合开火」，我捂耳朵！" % court.diplomacy.pact.shared
			action.text = "联合开火"
			target = action
		Step.VOLLEY:
			mood = Mood.SWEAT
			title.text = "3 / 3　阿啾　·　两门炮，听口令！"
			tip.text = "两炮得在一秒内打出去，才算齐射哦。"
			if court.siege.state.get("paired", -1) >= 0:
				title.text = "3 / 3　阿啾　·　齐射！"
				tip.text = "盯住这两发！砸中同一面墙更疼！"
			if court.siege.state.get("opened", -1) >= 0:
				mood = Mood.CHEER
				title.text = "3 / 3　阿啾　·　轰！墙开啦！"
				tip.text = "快看，追击弹能钻过缺口吗？"
		Step.WON:
			mood = Mood.CHEER
			title.text = "阿啾　·　咱们合力破墙啦！"
			tip.text = "下回让追击弹钻进去，直奔王城主炮！"
			if court.siege.core_total > 0:
				tip.text = "打中王城主炮啦！这封捷报我来送！"
				if court.siege.opener == ME and court.siege.core_side == PARTNER:
					title.text = "阿啾　·　你破墙，%s补炮！" % name_
					tip.text = "那半箱弹药没白送！捷报我来写！"
			leave.text = "回到首页"
		Step.RETRY:
			mood = Mood.SWEAT
			title.text = "阿啾　·　哎呀，差一点！"
			tip.text = "信还在我这儿。再练一次？不占存档哦。"
	if _redirect_target != target or _redirect_step != step:
		_redirect_until = 0
	if Time.get_ticks_msec() < _redirect_until:
		if step == Step.FOCUS:
			tip.text = "队长，这边这边！先点框里的「甲门」。"
		elif step == Step.FIRING:
			tip.text = "等我飞回来报战果！实战里集火冷却后就能换目标。"
		elif step == Step.LETTER and orders.share_letter.is_visible_in_tree():
			tip.text = "给盟友留几发嘛！点「平分火力」，咱们才能一起轰。"
	portrait.pose(mood, delta, main.battle_fx_enabled and not ArtStyle.low_effect())
	_layout()
	guide.mark(target, alternative)


func _layout() -> void:
	guide.size = main._view_size
	var w := clampf(guide.size.x - 424, 704, 800)
	ribbon.position = Vector2(floorf((guide.size.x - w) / 2), 5)
	ribbon.size = Vector2(w, 66)
	title.reset_size()
	tip.reset_size()
	title.position = Vector2(82, 6)
	tip.position = Vector2(82, 35)
	action.position = Vector2(w - 238, 12)
	action.size = Vector2(116, 42)
	leave.position = Vector2(w - 112, 12)
	leave.size = Vector2(100, 42)
