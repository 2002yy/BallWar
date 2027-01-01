extends ColorRect

signal equipped(card: int)

const Cards = preload("res://scripts/CourtCards.gd")
const Training = preload("res://scripts/ui/CourtTraining.gd")
const UI = preload("res://scripts/ui/NeutralTheme.gd")
const Academy = preload("res://scripts/ui/CourtAcademy.gd")
const HEIGHT := 646
var scroll := ScrollContainer.new()
var board := Control.new()
var choices: Array[Button] = []
var cancel := Button.new()
var confirm := Button.new()
var hand: Array[int] = []
var pick := -1
var reveal: Tween
var tabs: Array[Button] = []
var regular: Array[int] = []
var trial := false
var current_card := -1


func setup() -> void:
	color = Color("#07111d")
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	var center := CenterContainer.new()
	add_child(center)
	center.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	center.add_child(scroll)
	scroll.follow_focus = true
	scroll.add_child(board)
	board.draw.connect(_draw_page)
	for i in 3:
		var button := Button.new()
		button.name = "Offer%d" % i
		choices.append(button)
		board.add_child(button)
		button.mouse_default_cursor_shape = CURSOR_POINTING_HAND
		for state in ["normal", "hover", "pressed", "focus"]:
			button.add_theme_stylebox_override(state, StyleBoxEmpty.new())
		button.draw.connect(_draw_card.bind(button, i))
		button.pressed.connect(_choose.bind(i))
		button.mouse_entered.connect(button.queue_redraw)
		button.mouse_exited.connect(button.queue_redraw)
		button.focus_entered.connect(button.queue_redraw)
		button.focus_exited.connect(button.queue_redraw)
	for button in [cancel, confirm]:
		board.add_child(button)
		UI.apply_button(button, 17)
		button.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	cancel.text = "返回"
	cancel.pressed.connect(hide)
	confirm.pressed.connect(func(): equipped.emit(pick); hide())
	for i in 2:
		var tab := Button.new()
		tab.text = ["常规抽取", "新牌试玩"][i]
		tab.toggle_mode = true
		tab.mouse_default_cursor_shape = CURSOR_POINTING_HAND
		tab.pressed.connect(_switch.bind(i == 1))
		board.add_child(tab)
		UI.apply_button(tab, 17)
		tabs.append(tab)
	hide()


func refit(view: Vector2) -> void:
	var width := clampf(view.x - 36, 942, 1116)
	var page := Vector2(width, HEIGHT)
	scroll.custom_minimum_size = page.min(view - Vector2(12, 12))
	board.custom_minimum_size = page
	board.size = page
	var lane := floorf((width - 44) / 3.0)
	for i in 3:
		choices[i].position = Vector2(32 + lane * i, 106)
		choices[i].size = Vector2(lane - 20, 428)
	cancel.position = Vector2(32, 566)
	cancel.size = Vector2(108, 50)
	confirm.position = Vector2(width - 262, 566)
	confirm.size = Vector2(230, 50)
	for i in 2:
		tabs[i].position = Vector2(width - 306 + i * 142, 30)
		tabs[i].size = Vector2(132, 46)
	board.queue_redraw()


func edit(match_seed: int, current: int) -> void:
	regular = Cards.deal(match_seed)
	current_card = current
	_switch(current in Cards.TRIAL or (current < 0 and OS.get_environment("BALLWAR_TRIAL_CARDS") == "1"))


func _switch(use_trial: bool) -> void:
	if visible and trial == use_trial:
		tabs[int(trial)].set_pressed_no_signal(true)
		return
	trial = use_trial
	for i in 2:
		var lit := i == int(trial)
		tabs[i].set_pressed_no_signal(lit)
		var frame := UI.card_style(Training.MINT if lit else UI.BORDER)
		frame.bg_color = Color("#1d4148") if lit else Color("#162637")
		tabs[i].add_theme_stylebox_override("pressed" if lit else "normal", frame)
	hand = Cards.TRIAL if trial else regular
	pick = current_card if current_card in hand else -1
	if reveal:
		reveal.kill()
	show()
	reveal = create_tween().set_parallel()
	for i in 3:
		var button := choices[i]
		var info: Array = Cards.CARDS[hand[i]]
		button.accessibility_name = "%s，%s，%s" % [info[0], info[1], info[2]]
		button.modulate.a = 0
		reveal.tween_property(button, "modulate:a", 1.0, 0.18).set_delay(i * 0.07)
	_refresh()


func _choose(i: int) -> void:
	pick = -1 if pick == hand[i] else hand[i]
	_refresh()


func _refresh() -> void:
	if pick >= 0:
		Academy.dress(confirm, true)
	else:
		UI.apply_button(confirm, 17)
		confirm.remove_theme_color_override("font_focus_color")
		confirm.remove_theme_font_override("font")
	confirm.text = "携带「%s」  ▶" % Cards.CARDS[pick][0] if pick >= 0 else "不带锦囊"
	for button in choices:
		button.queue_redraw()
	board.queue_redraw()


func _line(canvas: Control, words: String, x: float, y: float, px: int, color_: Color, centered := true) -> void:
	var font := canvas.get_theme_default_font()
	if centered:
		x -= font.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x * 0.5
	canvas.draw_string(font, Vector2(x, y).round(), words, HORIZONTAL_ALIGNMENT_LEFT, -1, px, color_)


func _draw_page() -> void:
	var w := board.size.x
	board.draw_texture_rect_region(Training.ATLAS, Rect2(0, 0, w, HEIGHT), Rect2(0, 256, 1280, 640))
	_line(board, "王城锦囊", 32, 47, 30, UI.TEXT, false)
	_line(board, "免费三选一    /    点牌选择 → 确认携带，满足条件自动使用一次", 32, 79, 17, Training.MUTED, false)
	board.draw_rect(Rect2(0, 550, w, 96), Color("#0d1b2a"))
	board.draw_line(Vector2(32, 550), Vector2(w - 32, 550), UI.BORDER)
	var hint := "点选一张锦囊，开战前可更换" if pick < 0 else "再次点击已选锦囊可取消携带"
	_line(board, hint, 170, 586, 18, UI.TEXT, false)
	var rules := "新牌固定展示，与常规锦囊共用一个携带位" if trial else "五个流派共十张牌，每次抽取三个流派。同一种子牌面不变"
	_line(board, rules, 170, 612, 16, Training.MUTED, false)


func _draw_card(b: Button, slot: int) -> void:
	if hand.is_empty():
		return
	var id := hand[slot]
	var info: Array = Cards.CARDS[id]
	var tile: int = [7, 9, 8][slot] if trial else id
	var ink: Color = [Training.TINT[3], Training.TINT[4], Training.TINT[2]][slot] if trial else Training.TINT[id / 2]
	var chosen := pick == id
	var lit := chosen or b.is_hovered() or b.has_focus()
	var mid := b.size.x * 0.5
	var style := UI.card_style(ink if lit else Color(ink, 0.42))
	style.bg_color = Color("#0d1b2a").lerp(ink, 0.12 if chosen else 0.025)
	style.set_corner_radius_all(15)
	style.set_border_width_all(3 if chosen else 1)
	style.shadow_size = 9
	style.shadow_color = Color(ink, 0.21) if chosen else Color("#72040a11")
	b.draw_style_box(style, Rect2(Vector2.ZERO, b.size))
	var center := Vector2(mid, 119)
	for r in range(108, 52, -5):
		b.draw_circle(center, r, Color(ink, 0.025 if lit else 0.014))
	b.draw_arc(center, 73, 0, TAU, 96, Color(ink, 0.36), 1.5, true)
	b.draw_circle(center, 64, Color("#0e1a29"))
	b.draw_circle(center, 64, Color(ink, 0.7), false, 2.0, true)
	b.draw_texture_rect_region(Training.ATLAS, Rect2(center - Vector2(58, 58), Vector2(116, 116)), Rect2(tile * 128, 0, 128, 128))
	var label: String = ["反击", "外交", "谋略"][slot] if trial else Training.Build.SCHOOLS[id / 2]
	_line(b, label, 22, 36, 18, ink, false)
	_line(b, info[0], mid, 232, 28, UI.TEXT)
	b.draw_line(Vector2(32, 255), Vector2(b.size.x - 32, 255), Color(ink, 0.35))
	_line(b, info[1], mid, 292, 18, UI.TEXT)
	_line(b, info[2], mid, 329, 23, ink)
	_line(b, info[3], mid, 362, 16, Training.MUTED)
	var action := UI.card_style(ink if lit else Color(ink, 0.62))
	action.set_corner_radius_all(9)
	action.bg_color = ink if chosen or lit else Color("#102132").lerp(ink, 0.18)
	b.draw_style_box(action, Rect2(mid - 102, 377, 204, 39))
	_line(b, "已选中  ·  再点取消" if chosen else "选择" + info[0], mid, 403, 18, Academy.INK if lit else ink.lightened(0.20))
