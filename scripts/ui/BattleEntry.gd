extends Control

# Both routes use the regular setup sheet's validation and match builder.
signal deploy_requested(map_id: String, mode: int, seat: int, match_seed: int, scenario: String)
signal quick_requested(map_id: String, seat: int, match_seed: int, scenario: String)
signal resume_requested
signal lesson_requested

const Preview = preload("res://scripts/ui/WarTable.gd")
const Setup = preload("res://scripts/FormalPlaySetupPanel.gd")
const MenuTheme = preload("res://scripts/ui/NeutralTheme.gd")
const ActionSkin = preload("res://scripts/ui/CommandSkin.gd")
var _styled := ActionSkin.enabled()
const MAPS := [MapRules.ROYAL_COURT, MapRules.BRIDGEHEADS, MapRules.THRONE, MapRules.HEXAGON_6, MapRules.CLASSIC_PLAINS]
const SCENARIOS := ["court", "", "throne", "capitals", ""]
const ROUTES := ["七方王城", "八方外交", "中央王座", "双都暗战", "四方入门"]
const THEMES := ["身份推理", "远交近攻", "破门夺位", "秘密援军", "弹道练习"]
const OBJECTIVES := [
	"守住王城，或联手推翻君主。\n破城时，若野心家仍活着并占两座门楼，就由他独胜。",
	"每方都有一块中央飞地。找远邻做盟友，夹击身边的对手，消灭敌方炮塔。",
	"攻破两重城门，抢下中央 9 格。守住至少 4 格，连续 30 秒即可获胜。",
	"两座首都各有两名暗卫。击毁敌都主炮，全队获胜，阵亡也能赢。",
	"弹珠供火，炮弹夺地。击毁其余三方的炮塔，守住自己的主炮。"
]
const OPENINGS := [
	"第一次玩？点「首局教学」。\n练习集火、结盟和联合破墙。",
	"点远邻炮塔谈结盟，再点近敌发起合围。",
	"破门后敌人也能借道。\n先清侧翼，还是抢先进城？",
	"观察谁在替首都拦截火力，别急着暴露立场。",
	"让球落入左门翻倍，右门发射。"
]

var preview := Preview.new()
var tabs: Array[Button] = []
var headline := Label.new()
var title := Label.new()
var tip := Label.new()
var standard := TextureRect.new()
var silk := ShaderMaterial.new()
var side := Label.new()
var number := Label.new()
var hint := Label.new()
var command := Button.new()
var quick := Button.new()
var lesson := Button.new()
var watch := Button.new()
var opening := Label.new()
var choices := VBoxContainer.new()
var utilities := GridContainer.new()
var navigation := MarginContainer.new()
var thumbnails: Array[MapPreview] = []
var resume := Button.new()
var match_seed := Setup.random_setup_seed()
var _index := 0
var _seats := [2, 0, 0, 1, 0]


func _ready() -> void:
	name = "BattleEntry"
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	choices.name = "FeaturedRoutes"
	choices.size_flags_vertical = SIZE_EXPAND_FILL
	choices.add_theme_constant_override("separation", 10)
	for i in MAPS.size():
		var tab := Button.new()
		tab.name = "Route%d" % i
		tab.toggle_mode = true
		tab.size_flags_vertical = SIZE_EXPAND_FILL
		tab.custom_minimum_size.y = 42
		tab.text = ROUTES[i]
		MenuTheme.apply_button(tab, 19)
		tab.add_theme_font_override("font", preload("res://assets/ui/fonts/Strong.tres"))
		tab.alignment = HORIZONTAL_ALIGNMENT_LEFT
		for state in ["normal", "hover", "pressed", "disabled"]:
			tab.get_theme_stylebox(state).content_margin_left = 74
		tab.add_theme_color_override("font_pressed_color", Color("#ffda8b"))
		tab.add_theme_color_override("font_hover_pressed_color", Color("#ffda8b"))
		if _styled:
			ActionSkin.dress(tab, ActionSkin.Kind.ROUTE)
		var miniature := MapPreview.new()
		miniature.capitals = SCENARIOS[i] == "capitals"
		miniature.set_map(MAPS[i], MapRules.default_grid_size(MAPS[i]))
		miniature.mouse_filter = MOUSE_FILTER_IGNORE
		var mask := ShaderMaterial.new()
		mask.shader = preload("res://scripts/ui/MapLight.gdshader")
		mask.set_shader_parameter("lit", false)
		mask.set_shader_parameter("radius", 7.0)
		mask.set_shader_parameter("inset", 3.5)
		miniature.material = mask
		tab.add_child(miniature)
		thumbnails.append(miniature)
		var subtitle := Label.new()
		MenuTheme.apply_label(subtitle, 15, Color("#bccfdc"))
		subtitle.text = THEMES[i]
		subtitle.mouse_filter = MOUSE_FILTER_IGNORE
		tab.add_child(subtitle)
		tab.resized.connect(_fit_choice.bind(tab, miniature, subtitle))
		tab.pressed.connect(select_route.bind(i))
		choices.add_child(tab)
		tabs.append(tab)
	add_child(preview)
	standard.texture = preload("res://assets/ui/field_standard.png")
	standard.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	standard.mouse_filter = MOUSE_FILTER_IGNORE
	silk.shader = preload("res://scripts/ui/FieldStandard.gdshader")
	standard.material = silk
	add_child(standard)
	preview.seat_selected.connect(select_seat)
	for label in [headline, title, tip, opening, side, number, hint]:
		add_child(label)
		label.mouse_filter = MOUSE_FILTER_IGNORE
	tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title.add_theme_font_override("font", preload("res://assets/ui/fonts/Headline.tres"))
	side.add_theme_font_override("font", preload("res://assets/ui/fonts/Strong.tres"))
	tip.add_theme_constant_override("line_spacing", 5)
	opening.add_theme_constant_override("line_spacing", 4)
	opening.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	for button in [quick, command, watch, resume, lesson]:
		add_child(button)
	lesson.text = "首局教学"
	lesson.tooltip_text = "扮演叛军，练习集火、结盟和联合破墙。等你操作时停表，不占存档。"
	lesson.pressed.connect(func(): lesson_requested.emit())
	quick.pressed.connect(func(): quick_requested.emit(MAPS[_index], preview.seat, match_seed, SCENARIOS[_index]))
	command.text = "自定义部署"
	watch.text = "AI 观战"
	if not _styled:
		Setup.paint_action(quick)
	else:
		MenuTheme.apply_button(quick, 17)
	MenuTheme.apply_button(command, 16)
	MenuTheme.apply_button(watch, 16)
	MenuTheme.apply_button(lesson, 16, true)
	MenuTheme.apply_button(resume, 16, true)
	if _styled:
		ActionSkin.dress(quick, ActionSkin.Kind.PRIMARY, ActionSkin.Mark.START)
		ActionSkin.dress(command)
		ActionSkin.dress(watch, ActionSkin.Kind.QUIET, ActionSkin.Mark.WATCH)
		ActionSkin.dress(lesson, ActionSkin.Kind.QUIET, ActionSkin.Mark.LEARN)
		ActionSkin.dress(resume, ActionSkin.Kind.QUIET, ActionSkin.Mark.RESUME)
		lesson.add_theme_color_override("font_color", ActionSkin.COOL)
	resume.hide()
	resume.pressed.connect(func(): resume_requested.emit())
	command.pressed.connect(_open.bind(1))
	watch.pressed.connect(_open.bind(0))
	select_route(_index)
	resized.connect(_fit)
	_fit()


func _fit_choice(tab: Button, miniature: MapPreview, subtitle: Label) -> void:
	var extent := minf(50, tab.size.y - 10)
	miniature.material.set_shader_parameter("extent", Vector2.ONE * extent)
	_place(miniature, 38 - extent / 2, (tab.size.y - extent) / 2, extent, extent)
	subtitle.visible = tab.size.x >= 242
	_place(subtitle, tab.size.x - 86, (tab.size.y - 24) / 2, 72, 24)


func install_navigation(column: VBoxContainer, actions: Dictionary) -> void:
	# Inset the controls inside the existing rail. The divider and the
	# playable preview stay at their layout coordinates.
	navigation.size_flags_vertical = SIZE_EXPAND_FILL
	column.add_child(navigation)
	var groups := VBoxContainer.new()
	groups.add_theme_constant_override("separation", 20)
	navigation.add_child(groups)
	groups.add_child(choices)
	utilities.columns = 2
	utilities.add_theme_constant_override("h_separation", 12)
	utilities.add_theme_constant_override("v_separation", 10)
	groups.add_child(utilities)
	column.resized.connect(_fit_navigation.bind(column))
	_fit_navigation(column)
	for caption in actions:
		var utility := Button.new()
		utility.text = caption
		utility.custom_minimum_size.y = 39
		utility.size_flags_horizontal = SIZE_EXPAND_FILL
		MenuTheme.apply_button(utility, 16)
		if _styled:
			var marks := {"继续与存档": ActionSkin.Mark.SAVE, "玩法说明": ActionSkin.Mark.RULES,
				"经典对局": ActionSkin.Mark.CLASSIC, "退出游戏": ActionSkin.Mark.EXIT}
			ActionSkin.dress(utility, ActionSkin.Kind.QUIET, marks.get(caption, -1))
		utility.pressed.connect(actions[caption])
		utilities.add_child(utility)


func _fit_navigation(column: VBoxContainer) -> void:
	var pad := clampi(roundi(column.size.x * 0.065), 16, 28)
	for name_ in ["NavList", "SummaryPanel"]:
		var group := column.get_node_or_null(name_) as Control
		if group:
			group.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
			group.custom_minimum_size.x = maxf(0, column.size.x - pad * 2)
	navigation.add_theme_constant_override("margin_left", pad)
	navigation.add_theme_constant_override("margin_right", pad)
	navigation.add_theme_constant_override("margin_top", 6 if column.size.y >= 575 else 2)
	navigation.add_theme_constant_override("margin_bottom", 18 if column.size.y >= 575 else 10)


func refresh_palette(chosen: String, quality: String) -> void:
	var low := quality == GameConfig.QUALITY_LOW or preview.ArtStyle.low_effect()
	preview.set_quality(low)
	silk.set_shader_parameter("wind", 0.0 if low else 1.0)
	preview.palette = Setup.preview_palette(chosen, match_seed)
	for miniature in thumbnails:
		miniature.palette = preview.palette
		miniature.queue_redraw()
	select_seat(preview.seat)


static func saved_route(summary: Dictionary) -> String:
	var index := MAPS.find(summary.get("map_id", ""))
	if index >= 0 and SCENARIOS[index] == summary.get("scenario", ""):
		return ROUTES[index] + ("观战" if summary.get("spectating", false) else "")
	return ""


func refresh_resume(slot: int, playable: bool, detail: String, route := "") -> void:
	resume.tooltip_text = detail
	resume.visible = playable
	resume.text = "继续%s  ·  槽 %d" % [route if not route.is_empty() else "对局", slot]
	_fit()


func select_route(index: int) -> void:
	_index = index
	var map_id: String = MAPS[index]
	preview.capitals = SCENARIOS[index] == "capitals"
	preview.set_map(map_id, MapRules.default_grid_size(map_id))
	select_seat(_seats[index])
	title.text = ROUTES[index]
	headline.text = "%d 方    /    %s" % [MapRules.faction_count(map_id), THEMES[index]]
	tip.text = OBJECTIVES[index]
	watch.visible = SCENARIOS[index].is_empty()
	lesson.visible = index == 0
	quick.text = "快速开局 · 谋略   ▶" if index == 0 else "快速开局   ▶"
	if _styled:
		quick.text = quick.text.trim_suffix("   ▶")
	quick.tooltip_text = "使用空存档槽。自定义部署可选择难度和锦囊。" if index == 0 else "按当前地图和阵营开战，使用空存档槽。"
	_fit()
	for i in tabs.size():
		tabs[i].set_pressed_no_signal(i == index)


func select_seat(id: int) -> void:
	_seats[_index] = id
	preview.mark_seat(id)
	var names: Array = preview.palette.get("names", [])
	var faction: String = names[id] if id < names.size() else GameConfig.faction_name(id)
	silk.set_shader_parameter("livery", preview.preview_color(id))
	side.text = faction
	var role := "我方"
	if SCENARIOS[_index] == "court":
		role = "君主" if id == 0 else "隐藏身份"
	elif SCENARIOS[_index] == "capitals":
		role = "首都" if id in [0, 3] else "暗卫"
	opening.text = OPENINGS[_index]
	if role == "君主":
		opening.text = "你是公开的君主。用援金争取护驾，留意谁在抢第二座门楼。"
	elif role == "首都":
		opening.text = "你是公开的首都。观察谁在协防，找出两名暗卫。"
	number.text = "%s   /   %d 号位" % [role, id + 1]
	side.add_theme_color_override("font_color", preview.preview_color(id).lightened(0.46))


func deploy_intro() -> void:
	select_route(MAPS.find(MapRules.CLASSIC_PLAINS))
	_open(1)


func _open(mode: int) -> void:
	deploy_requested.emit(MAPS[_index], mode, preview.seat, match_seed, SCENARIOS[_index])


func _place(item: Control, x: float, y: float, w: float, h: float) -> void:
	item.position = Vector2(x, y).round()
	item.size = Vector2(w, h).round()


func _fit() -> void:
	if size.x < 1 or size.y < 1:
		return
	var small := size.x < 650 or size.y < 490
	var margin := 12 if small else 22
	var width := size.x - margin * 2
	var top := margin
	var height := size.y - top - margin
	var info_w := clampf(width * 0.35, 202 if small else 234, 316)
	var left := size.x - margin - info_w
	var map_w := width - info_w - margin
	var action_h := 38 if small else 48
	var bottom := size.y - margin
	var rows := 2 + int(resume.visible)
	var actions_y := bottom - (action_h + 8) * rows + 8
	var compact := actions_y - top < 224
	MenuTheme.apply_label(headline, 16, Color("#efc880"))
	MenuTheme.apply_label(title, 23 if small else 32)
	MenuTheme.apply_label(tip, 16 if small else 18, Color("#c7d6e4"))
	MenuTheme.apply_label(hint, 15 if small else 17, Color("#c7d6e4"))
	MenuTheme.apply_label(number, 15 if small else 16, Color("#e2d7ba"))
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hint.text = "点地图换阵营" if map_w < 268 else "点选地图上的炮塔或领土换阵营"
	_place(preview, margin, top, map_w, height - 38)
	_place(hint, margin, top + height - 30, map_w, 26)
	var y := top + maxf(0, (actions_y - top - 400) * 0.45)
	headline.visible = not compact
	_place(headline, left, y, info_w, 24)
	y += 32 if headline.visible else 0
	_place(title, left, y, info_w, 44)
	y += 56
	var available := actions_y - y
	var badge := 70 if available >= 215 else 36
	standard.visible = badge == 70
	tip.visible = available >= 125
	MenuTheme.apply_label(opening, 16, Color("#96e4d2"))
	opening.visible = available >= 294
	_place(tip, left, y, info_w, 116)
	_place(opening, left, y + 124, info_w, 76)
	side.add_theme_font_size_override("font_size", 23 if standard.visible else 18)
	if standard.visible:
		_place(standard, left - 4, actions_y - badge - 18, badge, badge)
		_place(side, left + badge + 6, actions_y - 84, info_w - badge - 6, 32)
		_place(number, left + badge + 6, actions_y - 50, info_w - badge - 6, 26)
	else:
		_place(side, left, actions_y - 44, 58, 32)
		_place(number, left + 60, actions_y - 44, info_w - 60, 32)
	_place(quick, left, actions_y, info_w, action_h)
	var sub_w := floorf((info_w - 8) * 0.5) if watch.visible or lesson.visible else info_w
	if _styled:
		var icon_size := 18 if sub_w >= 124 else (15 if sub_w >= 113 else 0)
		var current := command.get_theme_constant("icon_max_width") if command.icon != null else 0
		if current != icon_size:
			ActionSkin.mark(command, ActionSkin.Mark.DEPLOY if icon_size else -1, icon_size)
	_place(command, left, actions_y + action_h + 8, sub_w, action_h)
	_place(watch, left + info_w - sub_w, actions_y + action_h + 8, sub_w, action_h)
	_place(lesson, left + info_w - sub_w, actions_y + action_h + 8, sub_w, action_h)
	_place(resume, left, bottom - action_h, info_w, action_h)
