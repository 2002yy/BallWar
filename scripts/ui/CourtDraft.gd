extends ColorRect

signal equipped(card: int)

const Cards = preload("res://scripts/CourtCards.gd")
const Training = preload("res://scripts/ui/CourtTraining.gd")
const UI = preload("res://scripts/ui/NeutralTheme.gd")
const HEIGHT := 646
var scroll := ScrollContainer.new()
var board := Control.new()
var choices: Array[Button] = []
var cancel := Button.new()
var confirm := Button.new()
var hand: Array[int] = []
var pick := -1
var reveal: Tween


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
	board.queue_redraw()


func edit(match_seed: int, current: int) -> void:
	hand = Cards.deal(match_seed)
	pick = current if current in hand else -1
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
	confirm.text = "携带「%s」  ▶" % Cards.CARDS[pick][0] if pick >= 0 else "不带锦囊   ▶"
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
	_line(board, "免费三选一    /    达成条件后自动使用一次", 32, 79, 17, Training.MUTED, false)
	_line(board, "七方王城     ·     战前部署", w - 146, 47, 17, Training.MINT)
	board.draw_rect(Rect2(0, 550, w, 96), Color("#0d1b2a"))
	board.draw_line(Vector2(32, 550), Vector2(w - 32, 550), UI.BORDER)
	var hint := "点选一张锦囊，开战前可更换" if pick < 0 else "再次点击已选锦囊可取消携带"
	_line(board, hint, 170, 586, 18, UI.TEXT, false)
	_line(board, "五个流派共十张牌，每次抽取三个流派。同一种子牌面不变", 170, 612, 16, Training.MUTED, false)


func _draw_card(b: Button, slot: int) -> void:
	if hand.is_empty():
		return
	var id := hand[slot]
	var info: Array = Cards.CARDS[id]
	var school := id / 2
	var ink: Color = Training.TINT[school]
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
	b.draw_texture_rect_region(Training.ATLAS, Rect2(center - Vector2(58, 58), Vector2(116, 116)), Rect2(id * 128, 0, 128, 128))
	_line(b, Training.Build.SCHOOLS[school], 22, 36, 18, ink, false)
	_line(b, info[0], mid, 232, 28, UI.TEXT)
	b.draw_line(Vector2(32, 255), Vector2(b.size.x - 32, 255), Color(ink, 0.35))
	_line(b, info[1], mid, 292, 18, UI.TEXT)
	_line(b, info[2], mid, 329, 23, ink)
	_line(b, info[3], mid, 362, 16, Training.MUTED)
	_line(b, "✓   已选中" if chosen else "选择", mid, 405, 18, ink if lit else Training.MUTED)
