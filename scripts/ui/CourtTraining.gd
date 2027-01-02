extends ColorRect

signal applied(build: Dictionary)
signal researched(stats: Dictionary)

const Build = preload("res://scripts/CourtBuild.gd")
const UI = preload("res://scripts/ui/NeutralTheme.gd")
const ATLAS = preload("res://assets/ui/court_training.png")
const Academy = preload("res://scripts/ui/CourtAcademy.gd")
const TINT := [Color("#ffa477"), Color("#9fceff"), Color("#a2dda0"), Color("#ceadff"), Color("#69e0d3")]
const SKILLS := [
	["先遣装填", "首轮火力 6 → 7", "后续弹药", "第 16 秒再补 2 火力"],
	["工事", "初始建材 +5", "要塞", "初始建材共 +10"],
	["积蓄", "初始储备 +6", "军需", "初始储备共 +12"],
	["压制", "攻门集火 10 → 11 秒", "追击", "攻门集火延长至 12 秒"],
	["驿站", "驰援消耗 8 → 6 储备", "盟军补给", "驰援只耗 4 储备"],
]
const INK := Color("#0a1522")
const MINT := Color("#9de8d8")
const MUTED := Color("#b3c7d9")
const ROWS := [148, 375]
const HEIGHT := 668
var draft: Dictionary
var _deployed: Dictionary
var _deployed_card := -1
var _reduced_plan := {}
var budget: int
var merit: int
var stats: Dictionary
var academy := Button.new()
var study := Button.new()
var studying := false
var recommending := false
var recommend := Button.new()
var basic := Button.new()
var kit := Button.new()
var inspecting := false
var choices: Array[Button] = []
var pick := 0
var seat := -1
var favorite := 0
var rationale := ""
var primary := 0
var partner := 1
var quoted := false
var notice := ""
var styles: Array[Button] = []
var skills: Array[Button] = []
var confirm := Button.new()
var scroll := ScrollContainer.new()
var board := Control.new()
var reset := Button.new()
var cancel := Button.new()
const Glass = preload("res://scripts/ui/CourtGlass.gd")
const ActionSkin = preload("res://scripts/ui/CommandSkin.gd")
var _plate: Glass
var _pulse: Tween
var _lane := -1
var _progress := 0.0


func style_actions() -> void:
	ActionSkin.reveal(board)
	hidden.connect(_stop_pulse)


func _stop_pulse() -> void:
	if _pulse != null:
		_pulse.kill()
		_pulse = null
	if _lane >= 0:
		_lane = -1
		board.queue_redraw()


func _travel(t: float) -> void:
	_progress = t
	if _lane >= 0:
		skills[2 * _lane].queue_redraw()
		skills[2 * _lane + 1].queue_redraw()


func set_surface(mode: int) -> void:
	mode = Glass.resolve(mode, false)
	if _plate == null:
		_plate = Glass.new()
		_plate.show_behind_parent = true
		board.add_child(_plate)
	_plate.fit(Rect2(Vector2.ZERO, board.size), mode)
	board.queue_redraw()


var library = preload("res://scripts/ui/CourtLibrary.gd").new()
var presets := Button.new()
var card := -1
var card_changed := false
var seed_value := -1


func setup() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	color = Color("#07111d")
	var center := CenterContainer.new()
	add_child(center)
	center.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	center.add_child(scroll)
	scroll.follow_focus = true
	scroll.add_child(board)
	board.draw.connect(_draw_tree)
	presets.text = "预设分享"
	presets.pressed.connect(library.open)
	board.add_child(presets)
	Academy.dress(presets,false)
	for i in SKILLS.size():
		for j in 2:
			var button := Button.new()
			button.name = "Skill%d_%d" % [i, j + 1]
			button.accessibility_name = "%s %d 阶 %s %s" % [Build.SCHOOLS[i], j + 1, SKILLS[i][2 * j], SKILLS[i][2 * j + 1]]
			for state in ["normal", "pressed", "hover", "disabled", "focus"]:
				button.add_theme_stylebox_override(state, StyleBoxEmpty.new())
			button.pressed.connect(_choose.bind(i, j + 1))
			button.draw.connect(_draw_node.bind(button, i, j))
			button.mouse_entered.connect(board.queue_redraw)
			button.mouse_exited.connect(board.queue_redraw)
			skills.append(button)
			board.add_child(button)
	for j in 2:
		var button := Button.new()
		button.text = ["铺射   分点抢空门", "夺格   先打敌占格"][j]
		var icon := AtlasTexture.new()
		icon.atlas = ATLAS
		icon.region = Rect2(256 + 128 * j, 128, 128, 128)
		button.icon = icon
		button.add_theme_constant_override("icon_max_width", 26)
		button.add_theme_constant_override("h_separation", 10)
		button.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.pressed.connect(func(): draft.style = j; _refresh())
		styles.append(button)
	for i in Build.SCHOOLS.size():
		var option := Button.new()
		option.name = "Route%d" % i
		option.accessibility_name = Academy.NAMES[i]
		option.mouse_default_cursor_shape = CURSOR_POINTING_HAND
		for state in ["normal", "pressed", "hover", "disabled", "focus"]:
			option.add_theme_stylebox_override(state, StyleBoxEmpty.new())
		option.draw.connect(Academy.route.bind(self, option, i))
		option.pressed.connect(_preview.bind(i))
		board.add_child(option)
		choices.append(option)
	for button in [academy, study, recommend, basic, kit]:
		board.add_child(button)
		UI.apply_button(button, 17, true)
		button.add_theme_color_override("font_color", Color("#ffdb93"))
		button.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	academy.pressed.connect(_toggle_academy)
	recommend.pressed.connect(_toggle_advice)
	basic.text = "用二阶方案"
	basic.pressed.connect(func():
		draft = Academy.advice(pick, {"budget":budget, "learned":[]})
		primary = pick
		partner = Academy.ROUTES[pick][1]
		_switch_page(false))
	kit.pressed.connect(func(): _switch_page(false, false, true))
	study.pressed.connect(_study)
	reset.text = "重置加点"
	reset.pressed.connect(func(): draft.points.fill(0); _refresh())
	cancel.text = "返回"
	cancel.pressed.connect(_back)
	confirm.pressed.connect(func(): applied.emit(draft.duplicate(true)); hide())
	for button in [reset, cancel, confirm] + styles:
		board.add_child(button)
		UI.apply_button(button, 16)
		button.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	confirm.text = "应用方案"
	for button in [study, confirm, cancel, reset, recommend, academy, kit, basic]:
		Academy.dress(button, button == study or button == confirm)
	board.add_child(library)
	library.setup(self)
	hide()


func refit(view: Vector2) -> void:
	var width := clampf(view.x - 36, 960, 1260)
	var page := Vector2(width, HEIGHT)
	scroll.custom_minimum_size = page.min(view - Vector2(12, 12))
	board.custom_minimum_size = page
	board.size = page
	if _plate != null:
		_plate.fit(Rect2(Vector2.ZERO, page), _plate.mode)
	var line := Academy.split(width)
	var lane := (line - 36) / 5.0
	for i in skills.size():
		skills[i].position = Vector2(25 + (i / 2) * lane, ROWS[i % 2]).round()
		skills[i].size = Vector2(floorf(lane) - 11, 178)
	for i in choices.size():
		choices[i].position = Vector2(25, 151 + i * 83)
		choices[i].size = Vector2(line - 41, 76)
	presets.position = Vector2(width - 615,25)
	presets.size = Vector2(110,45)
	academy.position = Vector2(width - 176, 29)
	academy.size = Vector2(151, 48)
	recommend.position = Vector2(width - 339, 29)
	recommend.size = Vector2(151, 48)
	cancel.position = Vector2(24, 596)
	cancel.size = Vector2(114, 49)
	reset.position = Vector2(144, 596)
	reset.size = Vector2(118, 49)
	basic.position = Vector2(139,596)
	basic.size = Vector2(163,49)
	kit.position = Vector2(line+25,507)
	kit.size = Vector2(width-line-67,44)
	for i in 2:
		var span := (line - 330) * 0.5
		styles[i].position = Vector2(314 + i * (span + 6), 596)
		styles[i].size = Vector2(span, 49)
		styles[i].text = Build.STYLES[i] if span < 173 else ["铺射 · 抢空门", "夺格 · 打敌格"][i]
	for btn in [study, confirm]:
		btn.position = Vector2(line + 5, 591)
		btn.size = Vector2(width - line - 27, 59)
	board.queue_redraw()


func edit(build: Dictionary, available: int, earned := 0, profile := {}, selected_seat := -1) -> void:
	# Loading a preset replaces the draft, never this deployment snapshot.
	_deployed = build.duplicate(true)
	_deployed_card = card
	card_changed = false
	_reduced_plan = {}
	budget = available
	merit = earned
	stats = profile if profile.has("level") else {"merit": earned, "level": available, "funds": 0, "learned": [], "budget": available}
	seat = selected_seat
	_edit_draft(build)


func load_preset(plan: Dictionary, offered: int, reduced: bool) -> void:
	card = offered
	card_changed = true
	_reduced_plan = plan.duplicate(true) if reduced else {}
	_edit_draft(plan)


func has_changes() -> bool:
	return draft != _deployed or (card_changed and card != _deployed_card)


func deployment_label() -> String:
	if draft == _reduced_plan:
		return "预设已降阶  ·  尚未带入部署" if has_changes() else "预设已降阶  ·  与部署一致"
	return "尚未带入部署" if has_changes() else "已带入部署  ·  可直接返回"


func _edit_draft(build: Dictionary) -> void:
	draft = build.duplicate(true)
	primary = maxi(0, draft.points.find(3))
	partner = Build.support(draft)
	if partner < 0:
		partner = (primary + 1) % 5
	_switch_page(false)
	show()
	scroll.scroll_vertical = 0
	scroll.scroll_horizontal = 0


func _back() -> void:
	if library.visible:
		library.hide()
	elif inspecting:
		_switch_page(false)
	elif recommending:
		_switch_page(studying)
	elif studying:
		_switch_page(false)
	else:
		hide()


func _preview(i: int) -> void:
	pick = i
	_refresh()


func _toggle_advice() -> void:
	if not recommending:
		var tip := Academy.preferred(draft, stats, seat)
		favorite = tip.index
		rationale = tip.reason
		pick = favorite
	_switch_page(studying, not recommending)


func _toggle_academy() -> void:
	if recommending:
		primary = pick
		partner = Academy.ROUTES[pick][1]
		_switch_page(true)
	else:
		_switch_page(not studying)


func _switch_page(open: bool, advice := false, inspect_kit := false) -> void:
	presets.visible = not (open or advice or inspect_kit)
	inspecting = inspect_kit
	academy.visible = not inspecting
	recommend.visible = not inspecting
	recommending = advice
	studying = open
	quoted = false
	notice = ""
	recommend.text = "关闭推荐" if advice else "流派推荐"
	academy.text = "预览三阶" if advice else ("返回加点" if open else "三阶研修")
	study.visible = open or advice or inspecting
	for button in choices:
		button.visible = advice
	for button in skills:
		button.visible = not (advice or inspecting)
	for button in [reset, confirm] + styles:
		button.visible = not (open or advice or inspecting)
	_refresh()


func keep_evolution(plan: Dictionary) -> Dictionary:
	if draft.has("evolved") and plan.points == draft.points:
		plan.evolved = true
	return plan


func toggle_plan() -> Dictionary:
	var plan := draft.duplicate(true)
	if plan.has("evolved"):
		plan.erase("evolved")
	else:
		plan.evolved = true
	return plan


func _plan() -> Dictionary:
	var plan := {"style": draft.style, "points": [0, 0, 0, 0, 0]}
	plan.points[primary] = 3
	plan.points[partner] = 2
	return plan


func _study() -> void:
	if inspecting:
		draft = toggle_plan()
		_switch_page(false)
		return
	if recommending:
		var plan := Academy.advice(pick, stats)
		if Build.can_equip(plan, stats):
			draft = keep_evolution(plan)
			primary = pick
			partner = Academy.ROUTES[pick][1]
			_switch_page(false)
		return
	if not studying or study.disabled:
		return
	if primary in stats.learned:
		draft = keep_evolution(_plan())
		_switch_page(false)
		return
	if not quoted:
		quoted = true
		_refresh()
		return
	quoted = false
	notice = Build.purchase(primary, Build.PRICES[stats.learned.size()])
	stats = Build.profile()
	merit = stats.merit
	budget = stats.budget
	researched.emit(stats.duplicate(true))
	if notice.is_empty():
		notice = Build.SCHOOLS[primary] + "Ⅲ 已永久解锁，装配后请点「应用方案」"
	_refresh()


func _choose(i: int, tier: int) -> void:
	if studying:
		if tier == 1:
			if i == partner:
				partner = primary
			primary = i
		elif i != primary:
			partner = i
		quoted = false
		notice = ""
		_refresh()
		if ActionSkin.motion_enabled():
			_lane = i
			_progress = 0
			_pulse = create_tween()
			_pulse.tween_method(_travel, 0.0, 1.0, 0.25)
			_pulse.tween_callback(_stop_pulse)
		return
	if tier > budget:
		return
	var prev: int = draft.points[i]
	if prev == tier:
		draft.points[i] -= 1
	elif prev == 3:
		draft.points[i] = 2
	elif tier > prev + budget - Build.spent(draft) and budget <= 2 and tier == budget:
		draft.points.fill(0)
		draft.points[i] = tier
	elif tier <= prev + budget - Build.spent(draft):
		draft.points[i] = tier
	_refresh()
	if _plate != null and draft.points[i] > prev and ActionSkin.motion_enabled():
		_lane = i
		_progress = 0
		_pulse = create_tween()
		_pulse.tween_method(_travel, 0.0, 1.0, 0.30 if tier == 2 else 0.19)
		_pulse.tween_callback(_stop_pulse)


func _refresh() -> void:
	_stop_pulse()
	if Build.evolution_for(draft) < 0:
		draft.erase("evolved")
	basic.visible = recommending and budget == 5 and pick in stats.learned
	kit.visible = not (studying or recommending or inspecting) and Build.evolution_for(draft) >= 0
	kit.text = "查看 / 卸下进化" if draft.has("evolved") else "查看流派进化"
	var free := budget - Build.spent(draft)
	reset.disabled = free == budget
	var pending := confirm.visible and has_changes()
	cancel.text = "放弃草案" if pending else "返回"
	cancel.tooltip_text = "放弃草案，保留已解锁的主修" if pending else ""
	confirm.text = "应用方案  ·  免费带入部署" if pending else "返回部署"
	confirm.tooltip_text = "应用后返回部署，开战后记住选择" if pending else "当前方案与部署一致"
	if inspecting:
		study.disabled = false
		study.text = "卸下进化" if draft.has("evolved") else "装配进化"
	elif recommending:
		study.disabled = false
		study.text = "采用推荐方案"
		for option in choices:
			option.queue_redraw()
	elif studying:
		var n: int = stats.learned.size()
		study.disabled = false
		if primary in stats.learned:
			study.text = "装配此组合  ▸"
		elif stats.level < Build.REQUIRED[n]:
			study.text = "需要 Lv.%d" % Build.REQUIRED[n]
			study.disabled = true
		elif stats.funds < Build.PRICES[n]:
			study.text = "还差 %d 军资" % (Build.PRICES[n] - stats.funds)
			study.disabled = true
		else:
			study.text = ("确认解锁  ·  %d 军资" if quoted else "预览费用  ·  %d 军资") % Build.PRICES[n]
	for i in SKILLS.size():
		for j in 2:
			var btn := skills[2 * i + j]
			if studying:
				btn.disabled = j == 1 and i == primary
				btn.tooltip_text = Build.SCHOOLS[i] + ("Ⅲ · " + Build.EXPERT[i] if j == 0 else "Ⅱ · " + Build.SUPPORT[i])
				if j == 0 and i in stats.learned:
					btn.tooltip_text = "已研修  ·  " + btn.tooltip_text
				btn.accessibility_name = btn.tooltip_text
				btn.mouse_default_cursor_shape = CURSOR_ARROW if btn.disabled else CURSOR_POINTING_HAND
				btn.queue_redraw()
				continue
			btn.accessibility_name = "%s %d 阶 %s %s" % [Build.SCHOOLS[i], j + 1, SKILLS[i][2 * j], SKILLS[i][2 * j + 1]]
			var selected: bool = draft.points[i] > j
			var replace := budget <= 2 and j + 1 == budget
			btn.disabled = not replace and j + 1 > free + draft.points[i]
			btn.mouse_default_cursor_shape = CURSOR_ARROW if btn.disabled else CURSOR_POINTING_HAND
			if j >= budget:
				btn.tooltip_text = "首次占门、驰援盟友或完赛，下次部署解锁第 2 点"
			elif btn.disabled:
				btn.tooltip_text = "点亮的节点可退点，再选择这条路线"
			elif selected:
				btn.tooltip_text = "点击退回 1 点"
			elif j == 1:
				btn.tooltip_text = "专精%s，保留一阶效果" % Build.SCHOOLS[i]
			else:
				btn.tooltip_text = "选择%s一阶" % Build.SCHOOLS[i]
			btn.queue_redraw()
	for i in 2:
		var selected: bool = draft.style == i
		var box := UI.card_style(MINT if selected else UI.BORDER)
		box.bg_color = Color("#1d4148") if selected else Color("#162637")
		styles[i].add_theme_stylebox_override("normal", box)
		styles[i].add_theme_color_override("font_color", MINT if selected else UI.TEXT)
		styles[i].add_theme_color_override("icon_normal_color", MINT if selected else MUTED)
	board.queue_redraw()


func _draw_tree() -> void:
	if not draft.is_empty():
		Academy.draw(self)


func _draw_node(btn: Button, i: int, tier: int) -> void:
	if not draft.is_empty():
		Academy.skill(self, btn, i, tier)


func _input(event: InputEvent) -> void:
	if visible and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_back()
		get_viewport().set_input_as_handled()
