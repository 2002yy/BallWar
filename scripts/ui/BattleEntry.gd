extends Control

# A shortcut prepares the regular setup sheet. Only that sheet can start a match.
signal deploy_requested(map_id: String, mode: int, seat: int, match_seed: int)
signal resume_requested

const Preview = preload("res://scripts/ui/WarTable.gd")
const Setup = preload("res://scripts/FormalPlaySetupPanel.gd")
const MenuTheme = preload("res://scripts/ui/NeutralTheme.gd")
const MAPS := [MapRules.CLASSIC_PLAINS, MapRules.HEXAGON_6, MapRules.BRIDGEHEADS, MapRules.ROYAL_COURT]
const ROUTES := ["四方入门", "六方争霸", "八方外交", "七方王城"]
const TIPS := [
	"先看第一轮弹道，再决定扩产还是储备火力。",
	"进入部署可选经典征服、中央王座或双都暗战。",
	"开战后点远邻的炮塔结盟，再点近敌指定合围目标。",
	"中心是君主，外圈随机分配身份。看谁在攻城，谁在抢第二座门楼。"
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
var watch := Button.new()
var lab := Button.new()
var resume := Button.new()
var match_seed := Setup.random_setup_seed()
var _index := 2


func _ready() -> void:
	name = "BattleEntry"
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	for i in MAPS.size():
		var tab := Button.new()
		tab.toggle_mode = true
		tab.text = ROUTES[i]
		tab.pressed.connect(select_route.bind(i))
		add_child(tab)
		tabs.append(tab)
	add_child(preview)
	standard.texture = preload("res://assets/ui/field_standard.png")
	standard.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	standard.mouse_filter = MOUSE_FILTER_IGNORE
	silk.shader = preload("res://scripts/ui/FieldStandard.gdshader")
	standard.material = silk
	add_child(standard)
	preview.seat_selected.connect(select_seat)
	for label in [headline, title, tip, side, number, hint]:
		add_child(label)
		label.mouse_filter = MOUSE_FILTER_IGNORE
	tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	for button in [command, watch, lab, resume]:
		add_child(button)
	command.text = "部署指挥    ▶"
	watch.text = "AI 观战"
	lab.text = "战争实验室"
	resume.hide()
	resume.pressed.connect(func(): resume_requested.emit())
	command.pressed.connect(_open.bind(1))
	watch.pressed.connect(_open.bind(0))
	lab.pressed.connect(_open.bind(2))
	select_route(_index)
	resized.connect(_fit)
	_fit()


func refresh_palette(chosen: String, quality: String) -> void:
	var low := quality == GameConfig.QUALITY_LOW or preview.ArtStyle.low_effect()
	preview.set_quality(low)
	silk.set_shader_parameter("wind", 0.0 if low else 1.0)
	preview.palette = Setup.preview_palette(chosen, match_seed)
	select_seat(preview.seat)


func refresh_resume(slot: int, playable: bool, detail: String) -> void:
	resume.tooltip_text = detail
	resume.visible = playable
	resume.text = "继续槽 %d 的对局" % slot
	_fit()


func select_route(index: int) -> void:
	_index = index
	var map_id: String = MAPS[index]
	var seat_id := preview.seat
	preview.set_map(map_id, MapRules.default_grid_size(map_id))
	select_seat(seat_id if seat_id >= 0 and seat_id < MapRules.faction_count(map_id) else 0)
	title.text = Setup.BRIEFINGS[map_id][0]
	headline.text = "新局   /   %s   /   %d 方" % [Setup.BRIEFINGS[map_id][1], MapRules.faction_count(map_id)]
	tip.text = TIPS[index]
	watch.visible = map_id != MapRules.ROYAL_COURT
	lab.visible = watch.visible
	command.text = "部署王城    ▶" if not watch.visible else "部署指挥    ▶"
	for i in tabs.size():
		tabs[i].set_pressed_no_signal(i == index)


func select_seat(id: int) -> void:
	preview.mark_seat(id)
	var names: Array = preview.palette.get("names", [])
	var faction: String = names[id] if id < names.size() else GameConfig.faction_name(id)
	silk.set_shader_parameter("livery", preview.preview_color(id))
	side.text = faction
	number.text = "我方   /   %d 号位" % (id + 1)
	side.add_theme_color_override("font_color", preview.preview_color(id).lightened(0.46))


func _open(mode: int) -> void:
	deploy_requested.emit(MAPS[_index], mode, preview.seat, match_seed)


func _place(item: Control, x: float, y: float, w: float, h: float) -> void:
	item.position = Vector2(x, y).round()
	item.size = Vector2(w, h).round()


func _fit() -> void:
	if size.x < 1 or size.y < 1:
		return
	var small := size.x < 650 or size.y < 490
	var margin := 12 if small else 22
	var width := size.x - margin * 2
	var tab_w := (width - 8 * (tabs.size() - 1)) / tabs.size()
	var tab_h := 38 if small else 46
	for i in tabs.size():
		MenuTheme.apply_button(tabs[i], 16 if small else 18)
		tabs[i].add_theme_color_override("font_pressed_color", Color("#ffda8b"))
		tabs[i].add_theme_color_override("font_hover_pressed_color", Color("#ffda8b"))
		_place(tabs[i], margin + (tab_w + 8) * i, margin, tab_w, tab_h)
	var top := margin + tab_h + 12
	var height := size.y - top - margin
	var info_w := clampf(width * 0.35, 202 if small else 234, 316)
	var left := size.x - margin - info_w
	var map_w := width - info_w - margin
	var action_h := 38 if small else 48
	var bottom := size.y - margin
	var actions_y := bottom - action_h * (3 if resume.visible else 2) - (16 if resume.visible else 8)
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
	var y := top + maxf(0, (actions_y - top - 250) * 0.38)
	headline.visible = not compact
	_place(headline, left, y, info_w, 24)
	y += 30 if headline.visible else 0
	_place(title, left, y, info_w, 44)
	tip.visible = actions_y - y >= 174
	_place(tip, left, y + 56, info_w, 100)
	var badge := clampf(actions_y - y - 154, 54, 78)
	standard.visible = actions_y - y >= 214
	side.add_theme_font_size_override("font_size", 23 if standard.visible else 18)
	if standard.visible:
		_place(standard, left - 4, actions_y - badge - 12, badge, badge)
		var mid := actions_y - badge * 0.5 - 12
		_place(side, left + badge + 6, mid - 30, info_w - badge - 6, 32)
		_place(number, left + badge + 6, mid + 2, info_w - badge - 6, 26)
	else:
		_place(side, left, actions_y - 44, 58, 32)
		_place(number, left + 60, actions_y - 44, info_w - 60, 32)
	Setup.paint_action(command)
	_place(command, left, actions_y, info_w, action_h)
	var half := (info_w - 8) / 2
	MenuTheme.apply_button(watch, 14 if small else 16)
	MenuTheme.apply_button(lab, 14 if small else 16)
	_place(watch, left, actions_y + action_h + 8, half, action_h)
	_place(lab, left + half + 8, actions_y + action_h + 8, half, action_h)
	MenuTheme.apply_button(resume, 16, true)
	_place(resume, left, bottom - action_h, info_w, action_h)
