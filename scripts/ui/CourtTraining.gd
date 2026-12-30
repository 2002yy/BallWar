extends ColorRect

signal applied(build: Dictionary)
signal researched(stats: Dictionary)

const Build = preload("res://scripts/CourtBuild.gd")
const UI = preload("res://scripts/ui/NeutralTheme.gd")
const ATLAS = preload("res://assets/ui/court_training.png")
const CREST = preload("res://assets/ui/menu_insignia.png")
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
const ROWS := [132, 320]
const HEIGHT := 668
var draft: Dictionary
var budget: int
var merit: int
var stats: Dictionary
var academy := Button.new()
var study := Button.new()
var studying := false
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
	confirm.text = "应用方案"
	ActionSkin.mark(confirm, ActionSkin.Mark.APPLY, 22)
	ActionSkin.dress(cancel, ActionSkin.Kind.QUIET, ActionSkin.Mark.BACK)
	ActionSkin.dress(reset, ActionSkin.Kind.QUIET, ActionSkin.Mark.RESET)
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
	board.queue_redraw()


func set_surface(mode: int) -> void:
	mode = Glass.resolve(mode, false)
	if _plate == null:
		_plate = Glass.new()
		_plate.show_behind_parent = true
		board.add_child(_plate)
	_plate.fit(Rect2(Vector2.ZERO, board.size), mode)
	board.queue_redraw()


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
	for button in [academy, study]:
		board.add_child(button)
		UI.apply_button(button, 17, true)
		button.add_theme_color_override("font_color", Color("#ffdb93"))
		button.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	academy.pressed.connect(func(): _switch_page(not studying))
	study.pressed.connect(_study)
	reset.text = "重置加点"
	reset.pressed.connect(func(): draft.points.fill(0); _refresh())
	cancel.text = "返回"
	cancel.pressed.connect(_back)
	confirm.text = "应用方案    ▶"
	confirm.pressed.connect(func(): applied.emit(draft.duplicate(true)); hide())
	for button in [reset, cancel, confirm] + styles:
		board.add_child(button)
		UI.apply_button(button, 16)
		button.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	hide()


func refit(view: Vector2) -> void:
	var width := clampf(view.x - 36, 880, 1160)
	var page := Vector2(width, HEIGHT)
	scroll.custom_minimum_size = page.min(view - Vector2(12, 12))
	board.custom_minimum_size = page
	board.size = page
	if _plate != null:
		_plate.fit(Rect2(Vector2.ZERO, page), _plate.mode)
	var lane := (width - 44) / 5.0
	for i in skills.size():
		skills[i].position = Vector2(24 + (i / 2) * lane, ROWS[i % 2]).round()
		skills[i].size = Vector2(floorf(lane) - 4, 148)
	academy.position = Vector2(width - 166, 26)
	academy.size = Vector2(138, 52)
	reset.position = Vector2(144, 589)
	reset.size = Vector2(115, 48)
	study.position = Vector2(width - 264, 587)
	study.size = Vector2(236, 52)
	for i in 2:
		var span := (width - 232) * 0.5
		styles[i].position = Vector2(196 + i * (span + 10), 501)
		styles[i].size = Vector2(span, 52)
	cancel.position = Vector2(28, 589)
	cancel.size = Vector2(104, 48)
	confirm.position = Vector2(width - 246, 587)
	confirm.size = Vector2(218, 52)
	board.queue_redraw()


func edit(build: Dictionary, available: int, earned := 0, profile := {}) -> void:
	draft = build.duplicate(true)
	budget = available
	merit = earned
	stats = profile if profile.has("level") else {"merit": earned, "level": available, "funds": 0, "learned": []}
	primary = maxi(0, draft.points.find(3))
	partner = Build.support(draft)
	if partner < 0:
		partner = (primary + 1) % 5
	_switch_page(false)
	show()
	scroll.scroll_vertical = 0
	scroll.scroll_horizontal = 0


func _back() -> void:
	if studying:
		_switch_page(false)
	else:
		hide()


func _switch_page(open: bool) -> void:
	studying = open
	quoted = false
	notice = ""
	academy.text = "返回加点" if open else "三阶研修  ▸"
	study.visible = open
	for button in [reset, confirm] + styles:
		button.visible = not open
	_refresh()


func _plan() -> Dictionary:
	var plan := {"style": draft.style, "points": [0, 0, 0, 0, 0]}
	plan.points[primary] = 3
	plan.points[partner] = 2
	return plan


func _study() -> void:
	if not studying or study.disabled:
		return
	if primary in stats.learned:
		draft = _plan()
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
		notice = Build.SCHOOLS[primary] + "Ⅲ 已永久解锁，可免费装配"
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
	var free := budget - Build.spent(draft)
	reset.disabled = free == budget
	if studying:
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
			study.text = ("确认花费 %d 军资" if quoted else "研修  ·  %d 军资") % Build.PRICES[n]
	for i in SKILLS.size():
		for j in 2:
			var btn := skills[2 * i + j]
			if studying:
				btn.disabled = j == 1 and i == primary
				btn.tooltip_text = Build.SCHOOLS[i] + ("Ⅲ · " + Build.EXPERT[i] if j == 0 else "Ⅱ · " + Build.SUPPORT[i])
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


func _text(canvas: Control, text: String, pos: Vector2, px: int, tint: Color, centered := false) -> void:
	var font := canvas.get_theme_default_font()
	if centered:
		pos.x -= 0.5 * font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
	canvas.draw_string(font, pos.round(), text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, tint)


func _tile(canvas: Control, tile: int, center: Vector2, extent: float, tint := Color.WHITE) -> void:
	var side := Vector2.ONE * extent
	canvas.draw_texture_rect_region(ATLAS, Rect2((center - side * 0.5).round(), side),
		Rect2((tile % 10) * 128, (tile / 10) * 128, 128, 128), tint)


func _path(points: PackedVector2Array, tint: Color, active: bool) -> void:
	board.draw_polyline(points, INK, 6.0, true)
	if active:
		board.draw_polyline(points, Color(tint, 0.17), 9.0, true)
	board.draw_polyline(points, tint, 3.0 if active else 2.0, true)


func _draw_tree() -> void:
	if draft.is_empty():
		return
	var w := board.size.x
	var mid := w * 0.5
	var origin := Vector2(mid, 61)
	var themed := _plate != null and _plate.mode != Glass.MATTE
	board.draw_texture_rect_region(ATLAS, Rect2(0, 0, w, HEIGHT), Rect2(0, 256, 1280, 640),
		Color(1, 1, 1, 0.18 if themed else 1.0))
	if studying:
		_draw_academy(w)
		return
	# Each route starts at the same crest. Active paths are painted last.
	for lit in [false, true]:
		for i in SKILLS.size():
			var ranks: int = draft.points[i]
			if (ranks > 0) != lit:
				continue
			var first := skills[2 * i]
			var second := skills[2 * i + 1]
			var preview := second.is_hovered() and not second.disabled
			var hover := preview or (first.is_hovered() and not first.disabled)
			var x := first.get_rect().get_center().x
			var path := PackedVector2Array()
			for j in 31:
				path.append(origin.bezier_interpolate(Vector2(mid, 135), Vector2(x, 80), Vector2(x, 154), j / 30.0))
			var base := Color("#526b81")
			var soft := base.lerp(TINT[i], 0.6)
			_path(path, TINT[i] if lit else (soft if hover else base), lit)
			_path(PackedVector2Array([Vector2(x, 282), Vector2(x, 338)]),
				TINT[i] if ranks >= 2 else (soft if preview else base), ranks >= 2)
			var p := Vector2(x, 302)
			board.draw_colored_polygon(PackedVector2Array([p + Vector2(0,-6), p + Vector2(6,0),
				p + Vector2(0,6), p + Vector2(-6,0)]), TINT[i] if ranks >= 2 else Color("#7791a4"))
			if i == _lane and lit:
				var t := _progress * (1.5 if ranks == 2 else 1.0)
				var pt := path[mini(30, roundi(t * 30))]
				if t > 1:
					pt = Vector2(x, lerpf(282, 338, 2 * (t - 1)))
				board.draw_circle(pt, 9, Color(TINT[i], 0.32), true, -1, true)
				board.draw_circle(pt, 4, Color.WHITE, true, -1, true)
	board.draw_circle(origin, 48, INK, true, -1, true)
	board.draw_arc(origin, 48, 0, TAU, 80, Color("#557589"), 1.5, true)
	board.draw_texture_rect_region(CREST, Rect2(origin - Vector2(42,42), Vector2(84,84)), Rect2(0,0,384,384))
	_text(board, "王城专长", Vector2(29, 49), 28, UI.TEXT)
	_text(board, Build.summary(stats), Vector2(163, 48), 15, MINT)
	var hint := "首次占门、驰援或完赛，下局解锁第 2 点" if budget == 1 else "完赛得 20 功勋、5 军资，胜利或持门另有奖励"
	_text(board, hint, Vector2(30, 82), 16, MUTED)
	var left := budget - Build.spent(draft)
	_text(board, "剩余专长点", Vector2(w - 364, 53), 17, MUTED)
	_text(board, "%d / %d" % [left, budget], Vector2(w - 255, 55), 23, MINT)
	_text(board, "点击已选节点可退点", Vector2(w - 364, 82), 15, MUTED)
	if themed:
		board.draw_rect(Rect2(6, 479, w - 12, HEIGHT - 485), Color("#07132040"))
	else:
		board.draw_rect(Rect2(0, 479, w, HEIGHT - 479), Color("#0d1a29ef"))
	for y in [479, 572]:
		board.draw_line(Vector2(28, y), Vector2(w - 28, y), Color("#344d62"), 1)
	_text(board, "攻门射法", Vector2(30, 523), 19, UI.TEXT)
	_text(board, "免费 · 战中可切换", Vector2(30, 548), 15, MUTED)
	var combo := Build.combo(draft)
	_text(board, Build.title(draft) + "   /   " + Build.STYLES[draft.style], Vector2(278, 618 if combo.is_empty() else 606), 17, UI.TEXT)
	_text(board, combo, Vector2(278, 631), 16, MINT)


func _draw_academy(w: float) -> void:
	var n: int = stats.learned.size()
	var owned: bool = primary in stats.learned
	var plan := _plan()
	var tint: Color = TINT[primary]
	_text(board, "指挥官研修", Vector2(30, 50), 27, UI.TEXT)
	_text(board, Build.summary(stats), Vector2(200, 48), 18, MINT)
	_text(board, "已研修 %d / 5" % n, Vector2(w - 312, 48), 17, MUTED)
	var start: int = Build.MILESTONES[stats.level - 1]
	var ratio := 1.0
	if stats.level < Build.MILESTONES.size():
		ratio = clampf(float(merit - start) / (Build.MILESTONES[stats.level] - start), 0.0, 1.0)
	board.draw_rect(Rect2(32, 69, w - 365, 4), Color("#31445a"))
	board.draw_rect(Rect2(32, 69, (w - 365) * ratio, 4), MINT)
	_text(board, "主修  ·  选一系研修三阶，保留前两阶效果", Vector2(32, 114), 17, tint)
	_text(board, "研修等级    5  /  7  /  9  /  10  /  12", Vector2(w - 313, 114), 16, MUTED)
	var caption := "辅修  ·  另选一系二阶，获得额外加成"
	var caption_x := w - 328 if primary + partner <= 4 else 32.0
	_text(board, caption, Vector2(caption_x, 308), 16, MINT)
	var a := skills[primary * 2].get_rect().get_center().x
	var b := skills[partner * 2 + 1].get_rect().get_center().x
	var joint := (a + b) * 0.5
	_path(PackedVector2Array([Vector2(a, 276), Vector2(a, 282), Vector2(joint, 282), Vector2(joint, 320), Vector2(b, 320), Vector2(b, 326)]), Color(tint, 0.54), true)
	board.draw_rect(Rect2(14, 480, w - 28, 90), Color("#0d1e30ee"))
	_text(board, Build.title(plan), Vector2(34, 515), 21, UI.TEXT)
	_text(board, Build.combo(plan), Vector2(282, 515), 19, Color("#ffdb93"))
	var rules := "装配会替换当前 5 点草案，返回加点后可再调整。"
	if not owned:
		rules = "第 %d 系需 Lv.%d 和 %d 军资。研修立即保存，重新配点免费。" % [n + 1, Build.REQUIRED[n], Build.PRICES[n]]
	_text(board, rules, Vector2(34, 550), 16, MUTED)
	var help := "新组合可先预览，研修后可随时切换。"
	if owned:
		help = "主修已解锁，无需再次付费。"
	if quoted:
		help = "确认永久研修%sⅢ？扣除后还剩 %d 军资。" % [Build.SCHOOLS[primary], stats.funds - Build.PRICES[n]]
	_text(board, help if notice.is_empty() else notice, Vector2(154, 620), 16, MINT)


func _draw_node(btn: Button, i: int, tier: int) -> void:
	if draft.is_empty():
		return
	var active: bool = draft.points[i] > tier
	if studying:
		active = i == (primary if tier == 0 else partner)
	var locked := btn.disabled
	var hot := not btn.disabled and (btn.is_hovered() or btn.has_focus())
	var tint: Color = TINT[i]
	var center := Vector2(floorf(btn.size.x * 0.5), 46)
	var radius := 38.0 if tier == 0 else 34.0
	if _plate != null and btn.is_pressed() and not locked:
		radius -= 2.0
	var rim := tint if active or hot else (Color("#55677d") if locked else tint.darkened(0.32))
	if active or hot:
		for ring in range(1, 5):
			btn.draw_circle(center, radius + 3 * ring, Color(tint, 0.055), true, -1, true)
	btn.draw_circle(center, radius + 3, INK, true, -1, true)
	btn.draw_circle(center, radius, INK.lerp(tint, 0.28 if active else (0.16 if hot else 0.065)), true, -1, true)
	btn.draw_arc(center, radius, 0, TAU, 64, rim, 3.0 if active else 1.8, true)
	if active:
		btn.draw_arc(center, radius - 5, 0, TAU, 64, Color(tint, 0.52), 1, true)
	_tile(btn, 2 * i + tier, center, 46 if tier == 0 else 42, Color("#9aabbc") if locked else Color.WHITE)
	if active or (not studying and tier >= budget):
		var corner := center + Vector2(26, 24)
		btn.draw_circle(corner, 14, INK, true, -1, true)
		btn.draw_circle(corner, 12, tint if active else Color("#41526a"), true, -1, true)
		_tile(btn, 11 if active else 10, corner, 16, INK if active else Color.WHITE)
	var text: String = SKILLS[i][tier * 2]
	if tier == 0:
		text = Build.SCHOOLS[i] + " · " + text
	var detail: String = SKILLS[i][tier * 2 + 1]
	if studying:
		text = Build.SCHOOLS[i] + ("Ⅲ" if tier == 0 else "Ⅱ")
		if tier == 0 and i in stats.learned:
			text += " · 已修"
		detail = Build.EXPERT[i] if tier == 0 else ("不可同系" if locked else Build.SUPPORT[i])
	elif tier == 1 and draft.points[i] == 3:
		text = Build.SCHOOLS[i] + "Ⅲ · 已装配"
		detail = Build.EXPERT[i]
	_text(btn, text, Vector2(center.x, 111), 19, MUTED if locked else tint, true)
	_text(btn, detail, Vector2(center.x, 137), 15 if studying else 16, MUTED if locked else UI.TEXT, true)


func _input(event: InputEvent) -> void:
	if visible and event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		_back()
		get_viewport().set_input_as_handled()
