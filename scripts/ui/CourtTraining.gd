extends ColorRect

signal applied(build: Dictionary)

const Build = preload("res://scripts/CourtBuild.gd")
const GOALS := ["强化首轮", "提早建塔", "积攒储备", "持续攻门", "低耗驰援"]
const UI = preload("res://scripts/ui/NeutralTheme.gd")
const TINT := [Color("#ffac8d"), Color("#a3cef9"), Color("#a8dd98"), Color("#d0b6ff"), Color("#7ee1d2")]
const SKILLS := [
	["先遣装填", "首轮火力 6 → 7", "后续弹药", "第 16 秒再补 2 火力"],
	["工事", "初始建材 +5", "要塞", "初始建材共 +10"],
	["积蓄", "初始储备 +6", "军需", "初始储备共 +12"],
	["压制", "攻门集火 10 → 11 秒", "追击", "攻门集火延长至 12 秒"],
	["驿站", "驰援消耗 8 → 6 储备", "盟军补给", "驰援只耗 4 储备"],
]
var draft: Dictionary
var budget: int
var styles: Array[Button] = []
var skills: Array[Button] = []
var balance := Label.new()
var hint := Label.new()
var confirm := Button.new()
var scroll := ScrollContainer.new()
var card := PanelContainer.new()


func setup() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	color = Color("#080f17")
	var center := CenterContainer.new()
	add_child(center)
	center.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	center.add_child(card)
	UI.apply_panel(card, false, 12, 18)
	card.add_child(scroll)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var body := VBoxContainer.new()
	body.size_flags_horizontal = SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 10)
	scroll.add_child(body)
	var head := HBoxContainer.new()
	body.add_child(head)
	var badge := TextureRect.new()
	var atlas := AtlasTexture.new()
	atlas.atlas = preload("res://assets/ui/menu_insignia.png")
	atlas.region = Rect2(0, 0, 384, 384)
	badge.texture = atlas
	badge.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	badge.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	badge.custom_minimum_size = Vector2(46, 46)
	head.add_child(badge)
	head.add_child(_label("  王城专长", 24, UI.TEXT))
	UI.apply_label(balance, 18, Color("#98e6cf"))
	head.add_child(balance)
	head.add_theme_constant_override("separation", 12)
	var reset := _button("重置", 86)
	reset.pressed.connect(func(): draft.points.fill(0); _refresh())
	head.add_child(reset)
	UI.apply_label(hint, 16, UI.TEXT_MUTED)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(hint)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 6)
	body.add_child(grid)
	var heading := _label("流派", 16, UI.TEXT_MUTED)
	heading.size_flags_horizontal = SIZE_FILL
	grid.add_child(heading)
	grid.add_child(_label("一阶  /  1 点", 16, UI.TEXT_MUTED))
	grid.add_child(_label("二阶  /  共 2 点，保留一阶", 16, UI.TEXT_MUTED))
	for i in SKILLS.size():
		var branch := VBoxContainer.new()
		branch.custom_minimum_size.x = 106
		branch.size_flags_vertical = SIZE_SHRINK_CENTER
		branch.add_theme_constant_override("separation", 1)
		branch.add_child(_label(Build.SCHOOLS[i], 19, TINT[i]))
		branch.add_child(_label(GOALS[i], 15, UI.TEXT_MUTED))
		grid.add_child(branch)
		for j in 2:
			var btn := _button("", 0)
			btn.custom_minimum_size.y = 62
			btn.add_theme_color_override("font_disabled_color", Color("#9aafc1"))
			btn.pressed.connect(_choose.bind(i, j + 1))
			skills.append(btn)
			grid.add_child(btn)
	body.add_child(_label("攻门射法    ·    免费选择，战斗中可随时切换", 16, UI.TEXT_MUTED))
	var strip := HBoxContainer.new()
	strip.add_theme_constant_override("separation", 10)
	body.add_child(strip)
	for j in 2:
		var btn := _button(["铺射    分点抢空门", "夺格    优先打敌占格"][j], 0)
		btn.pressed.connect(func(): draft.style = j; _refresh())
		styles.append(btn)
		strip.add_child(btn)
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 12)
	body.add_child(bottom)
	var cancel := _button("取消", 90)
	cancel.pressed.connect(hide)
	bottom.add_child(cancel)
	confirm.size_flags_horizontal = SIZE_EXPAND_FILL
	confirm.custom_minimum_size.y = 46
	confirm.pressed.connect(func(): applied.emit(draft.duplicate(true)); hide())
	bottom.add_child(confirm)
	hide()


func _label(text: String, px: int, tint: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.size_flags_horizontal = SIZE_EXPAND_FILL
	UI.apply_label(label, px, tint)
	return label


func _button(text: String, width: int) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(width, 40)
	if width == 0:
		button.size_flags_horizontal = SIZE_EXPAND_FILL
	button.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	UI.apply_button(button, 16)
	return button


func refit(view: Vector2) -> void:
	card.custom_minimum_size = Vector2(minf(view.x - 24, 808), minf(view.y - 24, 638))
	scroll.custom_minimum_size = card.custom_minimum_size - Vector2(36, 36)


func edit(build: Dictionary, available: int) -> void:
	draft = build.duplicate(true)
	budget = available
	_refresh()
	show()
	scroll.scroll_vertical = 0


func _choose(i: int, tier: int) -> void:
	if tier > budget:
		return
	var prev: int = draft.points[i]
	if prev == tier:
		draft.points[i] -= 1
	elif tier == 2 or budget == 1:
		draft.points.fill(0)
		draft.points[i] = tier
	elif prev > 0 or Build.spent(draft) < budget:
		draft.points[i] = 1
	_refresh()


func _paint(btn: Button, active: bool, tint: Color) -> void:
	var box := UI.card_style(tint if active else UI.BORDER)
	if active:
		box.bg_color = Color("#192636").lerp(tint, 0.19)
		box.border_width_left = 5
	btn.add_theme_stylebox_override("normal", box)
	btn.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	btn.add_theme_color_override("font_color", tint if active else UI.TEXT)


func _refresh() -> void:
	var free := budget - Build.spent(draft)
	balance.text = "可用 %d / %d 点" % [free, budget]
	hint.text = "首次占门或驰援盟友，下局解锁第 2 点。选另一流派可直接换点。" if budget == 1 else "可混搭两项一阶。选择二阶会将两点全部投入该流派。再点已选项退点。"
	for i in SKILLS.size():
		for j in 2:
			var btn := skills[2 * i + j]
			var selected: bool = draft.points[i] > j
			btn.disabled = j >= budget or (j == 0 and budget == 2 and free == 0 and not selected)
			btn.text = ("◆ " if selected else "") + SKILLS[i][2 * j] + "\n" + SKILLS[i][2 * j + 1]
			_paint(btn, selected, TINT[i])
	for i in 2:
		_paint(styles[i], draft.style == i, Color("#98e6cf"))
	confirm.text = "应用方案    ·    %s    /    %s" % [Build.title(draft), Build.STYLES[draft.style]]


func _input(event: InputEvent) -> void:
	if visible and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		hide()
		get_viewport().set_input_as_handled()
