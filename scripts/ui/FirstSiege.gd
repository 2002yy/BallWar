extends CanvasLayer

# This is a disposable match. Only the clock and the input targets are guided.
# The normal gun, letter, pact, projectile and terrain systems decide the result.
const Court = preload("res://scripts/RoyalCourt.gd")
const UI = preload("res://scripts/ui/NeutralTheme.gd")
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
	var outline := Panel.new()

	func _has_point(point: Vector2) -> bool:
		for item in [target, alternative, pause]:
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
var _release_tick := -1
var _redirect_until := 0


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
	for item in [title, tip, action, leave]:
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


func _process(_delta: float) -> void:
	visible = main.first_siege == self and not get_tree().paused
	if not visible:
		return
	var tick: int = main.match_tick
	var name_: String = GameConfig.faction_name(PARTNER)
	var target: Control
	var alternative: Control
	action.visible = step in [Step.READY, Step.WON, Step.RETRY]
	action.text = "再练一次"
	match step:
		Step.FOCUS:
			title.text = "1 / 3    集火甲门    ·    等你下令"
			tip.text = "你是叛军。点亮框里的「甲门」，主炮会自动瞄准。"
			target = hud.markers[0]
			if hud.gatehouses[0].is_visible_in_tree():
				alternative = hud.gatehouses[0]
		Step.FIRING:
			if court.times[ME] < 0:
				title.text = "1 / 3    已瞄准甲门"
				tip.text = "看我方主炮。装填完成就会开火。"
			else:
				var left := ceili((Court.Offers.START - tick) / float(SECOND))
				title.text = "1 / 3    主炮正在集火" if court._attacking(ME, Court.FIRST_GATE, tick) else "1 / 3    集火结束    ·    %d 秒后来信" % left
				tip.text = "看甲门周围的九格。占到五格就能夺门。"
				if court.owners[0] == ME:
					title.text = "1 / 3    已夺甲门    ·    %d 秒后来信" % left
					tip.text = "别让野心家拿到两座门楼，否则破城时他可能独胜。"
				if left <= 5:
					tip.text = "你要推翻君主。有人出价拉拢你时，先看他想打谁。"
		Step.LETTER:
			orders.send.modulate.a = 0.4
			orders.decline_letter.modulate.a = 0.4
			if not orders.card.visible:
				title.text = "2 / 3    谁愿意帮你攻城？    ·    已停表"
				tip.text = "看左侧来信。你是叛军，选一个和你目标相同的盟友。"
				target = hud.letters[_letter]
				if court.offers.bids.size() == 2:
					alternative = hud.letters[1 - _letter]
			elif orders.terms_shown.get("index") != _letter:
				title.text = "2 / 3    护驾会帮君主守城"
				tip.text = "报酬虽高，目标却与你相反。关闭后再看另一封。"
				target = orders.dismiss
			else:
				title.text = "2 / 3    和%s缔结攻城密约    ·    已停表" % name_
				tip.text = "点「平分火力」。全收能多拿弹药，盟友却可能缺弹。"
				target = orders.share_letter
		Step.READY:
			title.text = "3 / 3    与%s共攻 32 秒    ·    各得 %d 火力" % [name_, court.diplomacy.pact.shared]
			tip.text = "点「联合开火」，看两门炮一起打向城墙。"
			action.text = "联合开火"
			target = action
		Step.VOLLEY:
			title.text = "3 / 3    合击列阵"
			tip.text = "等待双方装填。两炮相隔一秒内发射才算齐射。"
			if court.siege.state.get("paired", -1) >= 0:
				title.text = "3 / 3    双炮齐射"
				tip.text = "看城墙上的落点。两发打中同一面墙能多造成伤害。"
			if court.siege.state.get("opened", -1) >= 0:
				title.text = "3 / 3    缺口已打开"
				tip.text = "看追击弹。沿着缺口才有机会打到王城主炮。"
		Step.WON:
			title.text = "教学完成    ·    联合破墙"
			tip.text = "破墙后沿缺口追击，才能伤到王城主炮。"
			if court.siege.core_total > 0:
				tip.text = "王城主炮受损！实战中，选对盟友再平分火力。"
				if court.siege.opener == ME and court.siege.core_side == PARTNER:
					title.text = "破城接力！    你破墙，%s补炮" % name_
					tip.text = "平分火力，让盟友有弹药从缺口打中主炮。"
			leave.text = "回到首页"
		Step.RETRY:
			title.text = "这次合击没能破墙"
			tip.text = "点「再练一次」重新部署。练习不占存档。"
	if Time.get_ticks_msec() < _redirect_until:
		if step == Step.FOCUS:
			tip.text = "这一步只练甲门。实战可以直接点王城攻打主炮。"
		elif step == Step.FIRING:
			tip.text = "教学先看甲门战果。实战中集火冷却后就能换目标。"
		elif step == Step.LETTER and orders.share_letter.is_visible_in_tree():
			tip.text = "这次练平分，让盟友也能开火。实战可自行选全收。"
	_layout()
	guide.mark(target, alternative)


func _layout() -> void:
	guide.size = main._view_size
	var w := clampf(guide.size.x - 424, 660, 800)
	ribbon.position = Vector2(floorf((guide.size.x - w) / 2), 5)
	ribbon.size = Vector2(w, 66)
	title.position = Vector2(18, 6)
	tip.position = Vector2(18, 35)
	action.position = Vector2(w - 238, 12)
	action.size = Vector2(116, 42)
	leave.position = Vector2(w - 112, 12)
	leave.size = Vector2(100, 42)
