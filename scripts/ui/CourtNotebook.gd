extends PanelContainer

const Court = preload("res://scripts/RoyalCourt.gd")
const UI = preload("res://scripts/ui/NeutralTheme.gd")
const MINT := Color("#98ead2")
const MUTED := Color("#b2c7d8")
const AMBER := Color("#ffce8f")
var hud
var guide := VBoxContainer.new()
var ledger := VBoxContainer.new()
var tabs: Array[Button] = []
var factions: Array[Button] = []
var facts := []
var mission := Label.new()
var lesson := []
const Courier = preload("res://scripts/ui/CourtCourier.gd")
var courier := Courier.new()
var live_tip := Label.new()
var card := Label.new()
var clock := Label.new()
var receipt := Label.new()


func _label(parent, node: Label, px: int, tint: Color, width := 0) -> void:
	UI.apply_label(node, px, tint)
	node.custom_minimum_size.x = width
	node.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(node)


func _button(parent, text: String, pressed: Callable) -> Button:
	var btn := Button.new()
	UI.apply_button(btn, 17)
	btn.text = text
	btn.focus_mode = FOCUS_NONE
	btn.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	btn.pressed.connect(pressed)
	parent.add_child(btn)
	return btn


func setup(owner_hud) -> void:
	hud = owner_hud
	hide()
	var surface := UI.panel_style(false, 14, 30)
	surface.bg_color = Color("#152331")
	surface.content_margin_top = 18
	surface.shadow_size = 16
	add_theme_stylebox_override("panel", surface)
	custom_minimum_size.x = 540
	mouse_filter = MOUSE_FILTER_STOP
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 20)
	add_child(box)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 9)
	box.add_child(head)
	for name_ in ["战场线索", "三步上手"]:
		var tab := _button(head, name_, select_page.bind(tabs.size() == 1))
		tab.toggle_mode = true
		tab.custom_minimum_size = Vector2(94, 40)
		tab.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		tab.add_theme_color_override("font_color", MUTED)
		tab.add_theme_color_override("font_pressed_color", MINT)
		tab.add_theme_color_override("font_hover_pressed_color", MINT)
		for state in ["pressed", "hover_pressed"]:
			var underline := StyleBoxFlat.new()
			underline.draw_center = false
			underline.border_width_bottom = 2
			underline.border_color = MINT
			tab.add_theme_stylebox_override(state, underline)
		tabs.append(tab)
	_label(head, clock, 15, MUTED)
	clock.size_flags_horizontal = SIZE_EXPAND_FILL
	clock.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_button(head, "收起", _close).flat = true
	box.add_child(ledger)
	box.add_child(guide)
	guide.add_theme_constant_override("separation", 20)
	_label(guide, mission, 26, UI.TEXT)
	mission.add_theme_font_override("font", preload("res://assets/ui/fonts/Headline.tres"))
	for i in 3:
		var step := HBoxContainer.new()
		step.add_theme_constant_override("separation", 14)
		guide.add_child(step)
		var number := Label.new()
		_label(step, number, 17, MINT, 25)
		number.text = "%02d" % (i + 1)
		number.size_flags_vertical = SIZE_SHRINK_BEGIN
		var copy := VBoxContainer.new()
		copy.add_theme_constant_override("separation", 5)
		step.add_child(copy)
		var title := Label.new()
		var body := Label.new()
		_label(copy, title, 18, UI.TEXT)
		title.add_theme_font_override("font", preload("res://assets/ui/fonts/Strong.tres"))
		_label(copy, body, 17, MUTED)
		lesson.append([title, body])
	var message := HBoxContainer.new()
	message.add_theme_constant_override("separation", 10)
	guide.add_child(message)
	courier.custom_minimum_size = Vector2(46, 46)
	message.add_child(courier)
	_label(message, live_tip, 16, AMBER)
	ledger.add_theme_constant_override("separation", 8)
	for i in range(-1, 7):
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 10)
		ledger.add_child(row)
		var cells := []
		if i >= 0:
			var btn := _button(row, "", _inspect.bind(i))
			btn.custom_minimum_size.x = 69
			factions.append(btn)
			facts.append(cells)
		var titles := ["阵营", "身份", "最近集火", "公开宣言", "兑现情况", "当前线索"]
		for j in range(0 if i < 0 else 1, titles.size()):
			var line := Label.new()
			_label(row, line, 15 if i < 0 else 16, MUTED if i < 0 else UI.TEXT, [69, 55, 86, 78, 97, 97][j])
			line.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			line.text = titles[j]
			cells.append(line)
	var tip := Label.new()
	_label(ledger, tip, 15, MUTED)
	tip.text = "点阵营交涉  ·  宣言后 32 秒内集火命中才算兑现  ·  出局亮身份"
	_label(ledger, card, 16, MINT)
	_label(ledger, receipt, 16, AMBER)
	select_page(false)


func _close() -> void:
	hud.clues.button_pressed = false


func _inspect(f: int) -> void:
	if not is_visible_in_tree() or not ledger.visible or not hud.main._diplomacy_faction_alive(f):
		return
	_close()
	hud.get_parent().field_orders.inspect_gun(f)


func select_page(show_guide: bool) -> void:
	guide.visible = show_guide
	ledger.visible = not show_guide
	for i in 2:
		var active := i == int(show_guide)
		tabs[i].set_pressed_no_signal(active)
	reset_size()


func _teach(c, me: int, tick: int) -> void:
	var role: String = c.roles[me]
	mission.text = c.role(me)
	var target := "陛下，先看谁在轰城墙！"
	var first := "点攻城那人的炮塔，选「集火主炮」，咱们还他一炮！"
	var finish := "先别急着认人"
	var last := "轰城墙的也可能是野心家。得等他出局才知道身份。"
	if role == Court.GUARD:
		target = "队长，君主那边得有人守！"
		finish = "谁在假装护驾？"
		last = "今天帮咱守城的，也可能是野心家。盯着他占了几座门！"
	elif role == Court.REBEL:
		target = "队长，先凿个缺口！"
		first = "点中央王城，选「我方集火」。墙开了，炮弹才能钻进去。"
		finish = "小心有人抢功"
		last = "破城那一刻，野心家要是还活着又占两门，就他一个人赢！"
	elif role == Court.CLAIMANT:
		target = "嘘，咱们先抢门楼"
		first = "点门楼集火。九格里占五格，这座门就归咱了！"
		finish = "城可别破得太早"
		last = "没凑齐两门就先护城。破城时活着占两门，咱们独赢！"
	var deal := "我去给谁送信？"
	var talk := "点对方炮塔，选「%s」，再点你俩要一起打的目标。" % ("谈密约" if c.ai_level == Court.STRATEGIC else "密约")
	if c.offers.left(tick) > 0:
		deal = "两封信，只能答应一家" if c.offers.bids.size() > 1 else "来信啦，拆开瞧瞧？"
		var where := "点左侧来信" if hud.letters[0].visible else "收起后点来信"
		talk = where + ("。先看他让咱打谁，再比哪家给得多。" if c.offers.bids.size() > 1 else "。打谁、给多少，不合算咱就拒绝。")
	elif c.diplomacy.remaining(tick) > 0 and c.diplomacy.pact.status == Court.Envoys.AGREED:
		deal = "盟友到位，怎么配合？"
		talk = "轮到咱下令就点「发起合击」。战果我记在「战场线索」里。"
		if c.ai_level == Court.STRATEGIC and c.diplomacy.pact.foe != 0:
			deal = "接力追击"
			talk = "头一轮能穿过领地。谁先命中，另一方就有 5 秒补一炮！"
	var lines := [[target, first], [deal, talk], [finish, last]]
	if hud.main.bounty_active():
		mission.text = "赏金撤离 · 限时 60 秒"
		lines = [
			["先选目标", "点悬赏目标或敌方炮塔集火。第 5 秒起每隔 16 秒，全场各补 32 发。"],
			["一方最多 20 金", "主炮每损失 1 点耐久，射中它的人得 1 金，王城翻倍。取满就换目标。"],
			["撤离要留 4 秒", "满 32 金可撤离，40 和 50 金提升评价。自己主炮累计受伤 15 点就失败。"]
		]
	for i in 3:
		lesson[i][0].text = lines[i][0]
		lesson[i][1].text = lines[i][1]
	if hud.main.bounty_active():
		courier.pose(Courier.Mood.SALUTE)
		live_tip.text = "阿啾　撤离后停止收金，王城战提前结束也会失败！"
	elif c.offers.bids.any(_paid_siege):
		courier.pose(Courier.Mood.LETTER)
		live_tip.text = "阿啾　盟友缺弹？点「平分火力」，匀几发给他才好齐射！"
	else:
		courier.pose(Courier.Mood.SALUTE)
		live_tip.text = "阿啾　弹珠走右门补火力。齐射只等咱时，待发满 2 可抢装！"


func _paid_siege(bid: Array) -> bool:
	return bid[1] == 0 and bid[2] > 0


func refresh(me: int, tick: int) -> void:
	var c = hud.c
	var env = c.diplomacy
	var left := ceili(c.offers.left(tick) / 60.0)
	clock.text = "来信剩 %d 秒" % left if left > 0 else "战斗进行中"
	if hud.main.is_simulation_frozen():
		clock.text = "战斗暂停"
	if guide.visible:
		_teach(c, me, tick)
		return
	receipt.text = env.receipt(tick)
	receipt.visible = not receipt.text.is_empty()
	for f in 7:
		var live: bool = hud.main._diplomacy_faction_alive(f)
		var btn := factions[f]
		btn.text = "我方" if f == me else GameConfig.faction_name(f)
		btn.disabled = not live
		btn.add_theme_color_override("font_color", GameConfig.faction_color(f).lightened(0.48))
		btn.tooltip_text = "累计向王城集火 %d 次" % c.sieges[f]
		var row: Array = facts[f]
		row[0].text = c.visible_role(f, me, live)
		row[1].text = "—" if c.targets[f] < 0 else c.clue(f)
		if c.targets[f] == 0:
			row[1].text = "攻城 ×%d" % c.sieges[f]
		row[2].text = env.statement(f)
		row[3].text = env.proof_label(f, tick)
		row[4].text = c.public_read(f, tick) if live else "已出局"
		var proof: int = env.words[f].proof
		row[3].add_theme_color_override("font_color", MINT if proof > 0 else (AMBER if proof < 0 else MUTED))
		var shade := MUTED
		if live and (c.owners.count(f) >= 2 or row[4].text.contains("却") or proof < 0):
			shade = AMBER
		elif live and (c._attacking(f, 0, tick) or c.target_is_cover(f, tick) or c._intercepting(f, tick)):
			shade = MINT
		row[4].add_theme_color_override("font_color", shade)
	card.visible = c.card >= 0
	if card.visible:
		var info: Array = Court.Cards.CARDS[c.card]
		card.text = "%s  %s  ·  %s  →  %s" % ["已用" if c.spent else "锦囊", info[0], info[1], info[2]]
		if c.card in Court.Cards.TRIAL:
			card.text = "%s  ·  %s  /  %s" % [info[0], c.card_hint(hud.main.runtime, tick), info[3]]
