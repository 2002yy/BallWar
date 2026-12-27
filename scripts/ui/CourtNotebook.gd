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
var supply := Label.new()
var lesson := []
var live_tip := Label.new()
var card := Label.new()
var clock := Label.new()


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
	UI.apply_panel(self, false, 10, 16)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 13)
	add_child(box)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 9)
	box.add_child(head)
	for name_ in ["战场线索", "三步上手"]:
		var tab := _button(head, name_, select_page.bind(tabs.size() == 1))
		tab.toggle_mode = true
		tab.custom_minimum_size.x = 116
		tabs.append(tab)
	_label(head, clock, 15, MUTED)
	clock.size_flags_horizontal = SIZE_EXPAND_FILL
	clock.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_button(head, "收起", _close)
	box.add_child(ledger)
	box.add_child(guide)
	guide.add_theme_constant_override("separation", 9)
	_label(guide, mission, 21, MINT)
	_label(guide, supply, 16, MUTED)
	supply.text = "左侧弹珠落进右门会补充火力。火力用完，主炮就得等装填。"
	for i in 3:
		var title := Label.new()
		var body := Label.new()
		_label(guide, title, 18, AMBER)
		_label(guide, body, 17, UI.TEXT)
		lesson.append([title, body])
	_label(guide, live_tip, 16, MINT)
	ledger.add_theme_constant_override("separation", 5)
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
		tabs[i].add_theme_color_override("font_pressed_color", MINT)
		tabs[i].add_theme_stylebox_override("pressed", UI.card_style(MINT))
	reset_size()


func _teach(c, me: int, tick: int) -> void:
	var role: String = c.roles[me]
	mission.text = "你是%s  ·  %s" % [role, c.mission(me)]
	var first := "点正在攻城的炮塔，再点「集火主炮」。别只凭宣言认人。"
	var last := "守住中央主炮，消灭三名叛军。出局才会亮明身份。"
	if role == Court.REBEL:
		first = "点中央王城，再点「集火主炮」。先破墙，才能打到主炮。"
		last = "王城陷落就赢。但野心家若活着占两门，胜利会被夺走。"
	elif role == Court.CLAIMANT:
		first = "点甲、乙或丙门集火。九格占五格就能拿下这座门楼。"
		last = "先保住王城争取时间。活着占两门，再让王城陷落就独胜。"
	var talk := "点另一方炮塔选「密约」，再点共同目标。口头承诺可能是假的。"
	if c.ai_level == Court.STRATEGIC:
		talk = "点另一方炮塔选「谈密约」，再点共同目标。看清条件再答应。"
	if c.offers.left(tick) > 0:
		talk = "点来信比较目标和代价。答应一方，就会放弃另一方。" if c.offers.bids.size() > 1 else "点来信看条件。可以拒绝，不会自动成交。"
		if not hud.letters[0].visible:
			talk = "收起本页，" + talk
	elif c.diplomacy.remaining(tick) > 0 and c.diplomacy.pact.status == Court.Envoys.AGREED:
		talk = "密约已生效。看左侧密信核对命中，别把共同目标当成停火。"
	var lines := [["01   选目标，炮塔自动开火", first], ["02   找人一起打", talk], ["03   盯住胜负条件", last]]
	for i in 3:
		lesson[i][0].text = lines[i][0]
		lesson[i][1].text = lines[i][1]
	live_tip.text = "切到「战场线索」，对照对方说了什么、实际打谁。"
	if c.offers.bids.any(_paid_siege):
		live_tip.text = "攻城援金可以全收或平分。盟友缺弹时，平分更容易齐射。"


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
