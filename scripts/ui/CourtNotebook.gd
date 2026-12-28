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
	_label(guide, live_tip, 16, AMBER)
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
	var target := "拦截攻城者"
	var first := "看谁正在攻城。点他的炮塔，选「集火主炮」。"
	var finish := "认清敌友"
	var last := "攻城者也可能是野心家。出局后才会公开身份。"
	if role == Court.REBEL:
		target = "先破城墙"
		first = "点中央王城，选「集火主炮」。先破墙，才能打中主炮。"
		finish = "防止夺胜"
		last = "破城时，若野心家仍活着并占两门，就由他独胜。"
	elif role == Court.CLAIMANT:
		target = "抢下门楼"
		first = "点门楼集火，占下九格中的五格就能夺门。"
		finish = "把握破城时机"
		last = "没拿到两门就先护城。破城时活着占两门，你就独胜。"
	var deal := "找个盟友"
	var talk := "点其他炮塔，选「%s」，再点共同目标。" % ("谈密约" if c.ai_level == Court.STRATEGIC else "密约")
	if c.offers.left(tick) > 0:
		deal = "比较来信" if c.offers.bids.size() > 1 else "查看来信"
		var where := "点左侧来信" if hud.letters[0].visible else "收起后点来信"
		talk = where + ("，比较目标和报酬。只能选一方。" if c.offers.bids.size() > 1 else "，看目标和报酬，不合适就拒绝。")
	elif c.diplomacy.remaining(tick) > 0 and c.diplomacy.pact.status == Court.Envoys.AGREED:
		deal = "核对密约"
		talk = "需要下令时点「发起合击」。打开战场线索看密约战果。"
		if c.ai_level == Court.STRATEGIC and c.diplomacy.pact.foe != 0:
			deal = "接力追击"
			talk = "合击首轮穿过领地。先命中的一方给队友 5 秒追击一发。"
	var lines := [[target, first], [deal, talk], [finish, last]]
	for i in 3:
		lesson[i][0].text = lines[i][0]
		lesson[i][1].text = lines[i][1]
	live_tip.text = "右门补火力。齐射只差我方装弹时，待发满 2 可抢装。"
	if c.offers.bids.any(_paid_siege):
		live_tip.text = "盟友缺弹时，平分攻城援金更容易打出齐射。"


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
