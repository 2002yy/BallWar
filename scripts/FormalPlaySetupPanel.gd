extends CanvasLayer
class_name FormalPlaySetupPanel

# G5-B0 formal match creation UI. This is intentionally a compact setup sheet,
# not a second start menu. It only builds an initial config; live control stays
# with FactionAIState after the match starts.

const ACCENT := Color(0.827, 0.698, 0.478)
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const MapPreviewScript = preload("res://scripts/MapPreview.gd")
const CALLSIGN_PATH := "user://commander.cfg"
const Build = preload("res://scripts/CourtBuild.gd")
const Court = preload("res://scripts/RoyalCourt.gd")
var _training = preload("res://scripts/ui/CourtTraining.gd").new()
var _training_button := Button.new()
var _trial_button := Button.new()
var _series_button := Button.new()
var _trial_panel
const Cards = preload("res://scripts/CourtCards.gd")
var _draft = preload("res://scripts/ui/CourtDraft.gd").new()
var _draft_button := Button.new()
var _card := -1
var _card_seed := -1
var _profile := Build.profile()
var _commander_row := HBoxContainer.new()
var _callsign := LineEdit.new()

var _main = null
var _palette: Dictionary = {}
var _mode_option: OptionButton
var _faction_option: OptionButton
var _grid_option: OptionButton
var _map_option: OptionButton
var _rule_option: OptionButton
var _aggregation_option: OptionButton
var _rule_hint: Label
var _event_row: HBoxContainer
var _event_option: OptionButton
var _map_preview = null
var _map_rules_label: Label
var _map_tip: Label
var _tiles: Array[Button] = []
var _gallery: GridContainer
var _maze_button: Button
# Short names keep the whole roster visible even with the scroll bar.
const BRIEFINGS := {
	MapRules.CLASSIC_PLAINS: ["经典平原", "开阔战线", "四方各带 32 点火力开局。观察第一轮边界变化，再决定生产还是储备。"],
	MapRules.BORDER_FACILITY: ["边境设施", "争夺据点", "左右各有一座中立设施。先命中设施取得控制，再围绕它争夺边境。"],
	MapRules.BORDER_FORTRESS: ["边境堡垒", "反射防线", "永久墙无法击破。留意反弹路线，把副炮部署在能越过防线的位置。"],
	MapRules.HEXAGON_6: ["六方争霸", "双线防守", "六方从等角扇区出发。两翼同时接敌时，尝试与一侧邻国停战。"],
	MapRules.OCTAGON_8: ["八角笼", "密集混战", "八方各带 32 点火力。留意两侧邻国的消耗，储备火力再集中释放。"],
	MapRules.BRIDGEHEADS: ["八方飞地", "远交近攻", "被夹击时，向隔两席的远邻求援，组成三方联军。"],
	MapRules.RING_MAZE: ["环形迷宫", "错位突围", "沿对角线穿过缺口，或打通外环闸门。虚线演示墙面反弹路径，实战中炮弹会消耗火力。"],
	MapRules.STRATEGIC_CROSSROADS: ["十字路口", "破门争中", "暖色闸口可以击破。开路后尽早抢占中央 64 格中立领土。"],
	MapRules.FOUR_NATIONS: ["四国纷争", "非对称开局", "选工业可更快积累资源，选军事可用开局火力抢攻。"],
	MapRules.ROYAL_COURT: ["七方王城", "身份推理", "君主与两名禁卫要消灭三支叛军。叛军要击破王城主炮。"],
	MapRules.CENTRAL_CITADEL: ["中央孤城", "一城六国", "中央拥有环形射界。外围六国各自为战，可借停战集中攻城。"],
}
var _map_ids: Array[String] = []
var _win_option: OptionButton
var _minutes_spin: SpinBox
var _minutes_row: HBoxContainer
var _slot_option: OptionButton
var _seed_edit: LineEdit
var _status: Label
var _lab_box: VBoxContainer
var _controller_options: Array = []
var _personality_options: Array = []
var _faction_row: HBoxContainer
var _overwrite_dialog: ConfirmationDialog
var _pending_config: Dictionary = {}
var _overwrite_confirmed: bool = false
var _aggregation_user_selected: bool = false
# V07-0: live resize support for the formal setup sheet.
var _panel: PanelContainer = null
var _scroll: ScrollContainer = null
var _columns: GridContainer
var _header: BoxContainer
var _modes: HBoxContainer
var _mode_tabs := {}
var _gallery_box: VBoxContainer
var _focused := false
var _options_box: VBoxContainer
var _options_scroll: ScrollContainer
var _preview_title: Label
var _seat_grid: GridContainer
var _seats: Array[Button] = []
var _summary: Label
var _start: Button
var _drill := Button.new()
var _scenarios := HBoxContainer.new()
var _scenario := ""
const VARIANTS := {"": "经典征服", "throne": "中央王座", "capitals": "双都暗战", "court": "七方王城"}
var _advanced_box: VBoxContainer = null
var _advanced_toggle: Button = null
var _court_ai: OptionButton
var _advanced_expanded: bool = false
const NeutralThemeScript = preload("res://scripts/ui/NeutralTheme.gd")


func setup(main) -> void:
	_main = main
	layer = 120
	_build()
	_seed_edit.text_changed.connect(_refresh_palette)
	_refresh_palette(_seed_edit.text)
	_apply_map_selection()
	_refresh_visibility()


func _logical_view_size() -> Vector2:
	if _main != null and is_instance_valid(_main):
		var main_view = _main.get("_view_size")
		if main_view is Vector2:
			return main_view
	var viewport = get_viewport()
	if viewport != null:
		return viewport.get_visible_rect().size
	return Vector2(1120.0, 720.0)


func refit(view_size: Vector2) -> void:
	if _panel == null or not is_instance_valid(_panel):
		return
	var wide := view_size.x >= 1070
	var panel_w := minf(1200, view_size.x - 36) if wide else minf(620, view_size.x - 20)
	var panel_h := minf(684, maxf(290, view_size.y - 32))
	_columns.columns = (2 if _focused else 3) if wide else 1
	_gallery.columns = 3 if panel_w >= 385 else 2
	_gallery_box.custom_minimum_size.x = 352 if wide else 0
	_options_scroll.custom_minimum_size.x = (390 if _focused else 312) if wide else 0
	_options_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO if wide else ScrollContainer.SCROLL_MODE_DISABLED
	if not wide:
		_options_scroll.scroll_vertical = 0
	_map_preview.custom_minimum_size = Vector2(284 if wide else 0, clampf(panel_h - 310, 270, 370) if wide else 262)
	if wide and _focused:
		_map_preview.custom_minimum_size.y = clampf(panel_h - 302, 270, 382)
	for tile in _tiles:
		tile.custom_minimum_size.y = clampf((panel_h - 298) / 3, 80, 126) if wide else 82
	_header.vertical = panel_w < 690
	for tab in _mode_tabs.values():
		tab.custom_minimum_size.x = 94 if wide else 74
		tab.add_theme_font_size_override("font_size", 15 if wide else 12)
	_modes.add_theme_constant_override("separation", 6)
	_summary.visible = wide
	_start.custom_minimum_size.x = 214 if wide else 132
	if is_instance_valid(_main) and _main.is_mobile_layout:
		for action in [_draft_button, _training_button, _start]:
			action.custom_minimum_size.y = 50
	_scroll.custom_minimum_size = Vector2.ZERO
	_panel.custom_minimum_size = Vector2(panel_w, panel_h)
	_panel.size = _panel.custom_minimum_size
	_panel.position = ((view_size - _panel.size) * 0.5).floor()
	_training.refit(view_size)
	_draft.refit(view_size)


func _on_map_selected(index: int) -> void:
	if index < 0 or index >= _map_ids.size():
		return
	_apply_map_selection()


func _selected_map_id() -> String:
	if _map_option == null or _map_ids.is_empty():
		return MapRules.CLASSIC_PLAINS
	var index: int = _map_option.selected
	if index < 0 or index >= _map_ids.size():
		return MapRules.CLASSIC_PLAINS
	return _map_ids[index]


func _seat_name(id: int, nickname := false) -> String:
	if not _palette.is_empty() and id >= 0 and id < _palette.names.size():
		return _palette.nicknames[id] if nickname else _palette.names[id]
	return GameConfig.faction_nickname(id) if nickname else GameConfig.faction_name(id)


func _refresh_palette(raw_seed: String) -> void:
	var seed_text := raw_seed.strip_edges()
	if not seed_text.is_valid_int() or int(seed_text) != _card_seed:
		_equip(-1)
	_draft_button.disabled = not seed_text.is_valid_int()
	if not seed_text.is_valid_int():
		return
	_palette = preview_palette(str(_main.get("selected_palette_name")), int(seed_text))
	_apply_palette()


static func preview_palette(chosen: String, seed_value: int) -> Dictionary:
	if chosen == "默认随机":
		# Negative seeds request fresh entropy at launch. Use a stable sample here.
		var preview_rng := MatchRandom.new(maxi(0, seed_value))
		chosen = GameConfig.roll_palette(preview_rng.get_stream(MatchRandom.Stream.PALETTE))
	return GameConfig.palette_data(chosen)


func _apply_palette() -> void:
	_map_preview.palette = _palette
	for tile in _tiles:
		var preview = tile.get_node("Preview")
		preview.palette = _palette
		preview.queue_redraw()
	var map_id := _selected_map_id()
	for id in _faction_option.item_count:
		_faction_option.set_item_text(id, _faction_option_label(map_id, id))
	for id in _lab_box.get_child_count():
		var label: Label = _lab_box.get_child(id).get_child(0)
		label.text = _faction_row_label(map_id, id)
		label.add_theme_color_override("font_color", _map_preview.preview_color(id).lightened(0.35))
	_sync_seats()


func _faction_option_label(map_id: String, faction: int) -> String:
	var custom: bool = not MapRules.faction_setup(map_id).is_empty()
	if custom:
		return "%s（%s）" % [MapRules.faction_display_name(map_id, faction), _seat_name(faction, true)]
	return _seat_name(faction, true)


func _faction_row_label(map_id: String, faction: int) -> String:
	if not MapRules.faction_setup(map_id).is_empty():
		return MapRules.faction_display_name(map_id, faction)
	return _seat_name(faction, true)


func _rebuild_faction_options(faction_count: int, map_id: String = MapRules.CLASSIC_PLAINS) -> void:
	if _faction_option == null:
		return
	var keep: int = _faction_option.get_selected_id()
	_faction_option.clear()
	for faction in range(faction_count):
		_faction_option.add_item(_faction_option_label(map_id, faction), faction)
	if keep < 0 or keep >= faction_count:
		keep = 0
	_faction_option.select(keep)


func _rebuild_grid_options(map_id: String) -> void:
	if _grid_option == null:
		return
	var allowed: Array = MapRules.allowed_grid_sizes(map_id)
	var default_grid: int = MapRules.default_grid_size(map_id)
	_grid_option.clear()
	var selected_index: int = 0
	for idx in range(allowed.size()):
		var grid_value: int = int(allowed[idx])
		_grid_option.add_item("%d\u00d7%d" % [grid_value, grid_value], grid_value)
		if grid_value == default_grid:
			selected_index = idx
	if allowed.size() > 0:
		_grid_option.select(selected_index)


func _rebuild_lab_rows(faction_count: int, map_id: String = MapRules.CLASSIC_PLAINS) -> void:
	if _lab_box == null:
		return
	for child in _lab_box.get_children():
		_lab_box.remove_child(child)
		child.queue_free()
	_controller_options.clear()
	_personality_options.clear()
	var persona_labels: Array = ["\u5f3a\u653b", "\u7ecf\u6d4e", "\u6838\u5f39", "\u9632\u5b88"]
	for faction in range(faction_count):
		var row := HBoxContainer.new()
		var name_label := Label.new()
		name_label.text = _faction_row_label(map_id, faction)
		name_label.custom_minimum_size = Vector2(42, 0)
		name_label.add_theme_color_override("font_color", _map_preview.preview_color(faction).lightened(0.35))
		row.add_child(name_label)
		var controller := OptionButton.new()
		controller.add_item("AI", int(FactionAIState.Controller.AI))
		controller.add_item("玩家", int(FactionAIState.Controller.HUMAN))
		controller.select(0)
		row.add_child(controller)
		_controller_options.append(controller)
		var personality := OptionButton.new()
		for persona in range(4):
			personality.add_item(str(persona_labels[persona]), persona)
		personality.select(faction % 4)
		row.add_child(personality)
		_personality_options.append(personality)
		_lab_box.add_child(row)


func _apply_map_selection() -> void:
	var map_id: String = _selected_map_id()
	var faction_count: int = MapRules.faction_count(map_id)
	_rebuild_faction_options(faction_count, map_id)
	_rebuild_grid_options(map_id)
	_rebuild_lab_rows(faction_count, map_id)
	_apply_recommended_aggregation(faction_count)
	_refresh_map_preview()


# M1-6B T4: recommended new-match default aggregation by faction count. Old
# saves and existing mid-match configs keep their recorded weight; the player
# can still explicitly choose any of 1/2/4 in setup.
static func default_aggregation_weight_for_faction_count(faction_count: int) -> int:
	var count: int = maxi(2, int(faction_count))
	if count >= 7:
		return 4
	if count >= 5:
		return 2
	return 1


func _on_aggregation_selected(_index: int) -> void:
	# Any signal from the OptionButton is a deliberate player choice; keep it
	# across later map changes until a fresh setup panel is opened.
	_aggregation_user_selected = true


func _apply_recommended_aggregation(faction_count: int) -> void:
	if _aggregation_option == null:
		return
	var recommended: int = default_aggregation_weight_for_faction_count(faction_count)
	if not _aggregation_user_selected:
		var index: int = _aggregation_option.get_item_index(recommended)
		if index >= 0:
			_aggregation_option.select(index)
	_aggregation_option.tooltip_text = "按人数推荐默认 ×%d（2–4方 ×1 / 5–6方 ×2 / 7–8方 ×4）；可手动选择，开局后锁定，旧存档保留原档位" % recommended


func _select_aggregation_weight(weight: int) -> void:
	if _aggregation_option == null:
		return
	var index: int = _aggregation_option.get_item_index(weight)
	if index >= 0:
		_aggregation_option.select(index)


func _choose_scenario(value: String) -> void:
	_scenario = value
	_rebuild_grid_options({"throne": MapRules.THRONE, "court": MapRules.ROYAL_COURT}.get(value, _selected_map_id()))
	_refresh_map_preview()


func _refresh_map_preview() -> void:
	if _map_option == null or _grid_option == null:
		return
	var map_id: String = _map_ids[_map_option.selected] if not _map_ids.is_empty() else MapRules.CLASSIC_PLAINS
	var base := MapRules.CENTRAL_CITADEL if _scenario == "court" else MapRules.HEXAGON_6
	if map_id != base or _mode() != FormalMatchConfigScript.PLAY_COMMAND:
		if _scenario in ["court", "throne"]:
			_rebuild_grid_options(map_id)
		_scenario = ""
	if _scenario == "throne":
		map_id = MapRules.THRONE
	elif _scenario == "court":
		map_id = MapRules.ROYAL_COURT
	var grid: int = _grid_option.get_selected_id()
	if _map_preview != null:
		_map_preview.capitals = _scenario == "capitals"
		_map_preview.set_map(map_id, grid)
	if _map_rules_label != null:
		var summary := MapRules.rules_summary(map_id)
		var title := MapRules.display_name(map_id)
		_map_rules_label.text = summary if summary.begins_with(title) else title + "\n" + summary
	if _map_tip != null:
		var brief: Array = BRIEFINGS.get(map_id, [MapRules.display_name(map_id), "战场", ""])
		_map_tip.text = "%s   ·   %d 方   ·   %d×%d\n%s" % [brief[1], MapRules.faction_count(map_id), grid, grid, brief[2]]
		if _scenario == "throne":
			_map_rules_label.text = "破门后，各方都能借道。敌方夺到 9 格立即易主。"
			_map_tip.text = "72×72  ·  可先打侧翼，或破两重铜门。\n中央占 9 格，保住至少 4 格达 30 秒。"
		elif _scenario == "capitals":
			_map_tip.text = "两都对峙  ·  其余四席各有密令\n击毁敌都主炮，全队获胜。阵亡仍可赢。"
			_map_rules_label.text = "一、四号位是首都，双方各有两名秘密援军。"
		_map_tip.add_theme_color_override("font_color", ACCENT)
	if _maze_button != null:
		_maze_button.disabled = _map_option.disabled
		_maze_button.set_pressed_no_signal(map_id == MapRules.RING_MAZE)
		_maze_button.text = "实验室   ·   环形迷宫已选中" if map_id == MapRules.RING_MAZE else "进入战争实验室   ·   试玩环形迷宫"
		if map_id == MapRules.RING_MAZE and _win_option.selected == 1:
			_maze_button.text = "环形迷宫   ·   限时 %d 分钟   ·   高级选项可调" % int(_minutes_spin.value)
		_maze_button.tooltip_text = "动态战争仅限经典平原" if _maze_button.disabled else "指挥模式保留玩家席位，观战模式全员 AI。可在下方调整。"
	_sync_seats()
	for i in _tiles.size():
		var tile := _tiles[i]
		var selected := i == _map_option.selected
		if _map_ids[i] == MapRules.CENTRAL_CITADEL:
			var shown := MapRules.ROYAL_COURT if _scenario == "court" else MapRules.CENTRAL_CITADEL
			tile.get_node("Caption").text = MapRules.display_name(shown)
			tile.get_node("Preview").set_map(shown, MapRules.default_grid_size(shown))
			tile.set_meta("tip", BRIEFINGS[shown][2])
		tile.set_pressed_no_signal(selected)
		tile.disabled = _map_option.disabled
		tile.self_modulate = Color(1, 1, 1, 0.38) if tile.disabled and not selected else Color.WHITE
		tile.get_node("Preview").modulate = Color(0.5, 0.5, 0.5) if tile.disabled and not selected else Color.WHITE
		tile.get_node("Caption").add_theme_color_override("font_color", ACCENT if selected else NeutralThemeScript.TEXT_MUTED)
		tile.tooltip_text = "动态战争仅限经典平原，请先切回标准战争" if tile.disabled else tile.get_meta("tip")


func _sync_lab_map() -> void:
	var index := _map_ids.find(MapRules.RING_MAZE)
	if _mode() == FormalMatchConfigScript.PLAY_LAB:
		if index < 0:
			_map_option.add_item(MapRules.display_name(MapRules.RING_MAZE), _map_ids.size())
			_map_ids.append(MapRules.RING_MAZE)
	elif index >= 0:
		var reset := _map_option.selected == index
		if reset:
			_map_option.select(_map_ids.find(MapRules.CLASSIC_PLAINS))
		_map_option.remove_item(index)
		_map_ids.remove_at(index)
		if reset:
			_apply_map_selection()


func _open_maze() -> void:
	if _map_option.disabled:
		return
	var player := _faction_option.get_selected_id() if _mode() == FormalMatchConfigScript.PLAY_COMMAND else -1
	if _mode() != FormalMatchConfigScript.PLAY_LAB:
		_win_option.select(1)
		_minutes_spin.value = 10
	_mode_option.select(2)
	_refresh_visibility()
	_choose_tile(_map_ids.find(MapRules.RING_MAZE))
	if player >= 0:
		_controller_options[player if player < _controller_options.size() else 0].select(1)


func _choose_tile(index: int) -> void:
	if _map_option.disabled or index < 0 or index >= _map_ids.size():
		return
	if _map_option.selected != index:
		_map_option.select(index)
		_on_map_selected(index)
	else:
		_refresh_map_preview()


func _build_gallery() -> GridContainer:
	var gallery := GridContainer.new()
	gallery.columns = 4
	gallery.add_theme_constant_override("h_separation", 6)
	gallery.add_theme_constant_override("v_separation", 5)
	for i in _map_ids.size():
		var id := _map_ids[i]
		var tile := Button.new()
		var brief: Array = BRIEFINGS.get(id, [MapRules.display_name(id), "战场", ""])
		tile.name = "Map_" + id
		tile.set_meta("tip", brief[2])
		tile.toggle_mode = true
		tile.custom_minimum_size = Vector2(94, 79)
		tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tile.pressed.connect(_choose_tile.bind(i))
		var preview := MapPreviewScript.new()
		preview.name = "Preview"
		preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
		preview.set_map(id, MapRules.default_grid_size(id))
		tile.add_child(preview)
		preview.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		preview.offset_top = 6
		preview.offset_bottom = -27
		var caption := Label.new()
		caption.name = "Caption"
		caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		caption.text = brief[0]
		caption.add_theme_font_size_override("font_size", 15)
		tile.add_child(caption)
		caption.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
		caption.offset_top = -28
		gallery.add_child(tile)
		_tiles.append(tile)
	return gallery


func _column(title: String, parent: Container = _columns) -> VBoxContainer:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 11)
	parent.add_child(column)
	var label := Label.new()
	label.text = title
	label.add_theme_font_size_override("font_size", 18)
	column.add_child(label)
	return column


func apply_entry(map_id: String, mode: int, seat: int, match_seed: int, scenario: String = "") -> void:
	# Keep the full catalogue for internal scenarios and save compatibility.
	# A home selection goes directly to its own deployment, without map switching.
	_focused = true
	_gallery_box.hide()
	_modes.hide()
	_rule_option.get_parent().hide()
	_rule_hint.hide()
	_win_option.get_parent().hide()
	_advanced_toggle.tooltip_text = "种子和存档槽"
	_advanced_toggle.text = "种子与存档槽 ▸"
	_seed_edit.text = str(match_seed)
	_refresh_palette(_seed_edit.text)
	_set_mode(mode)
	var base: String = {MapRules.ROYAL_COURT: MapRules.CENTRAL_CITADEL, MapRules.THRONE: MapRules.HEXAGON_6}.get(map_id, map_id)
	_choose_tile(_map_ids.find(base))
	if map_id == MapRules.ROYAL_COURT:
		_choose_scenario("court")
	elif map_id == MapRules.THRONE:
		_choose_scenario("throne")
	elif scenario == "capitals" and map_id == MapRules.HEXAGON_6:
		_choose_scenario("capitals")
	_select_seat(seat)


func _set_mode(id: int) -> void:
	_mode_option.select(id)
	_refresh_visibility()
	_scroll.scroll_vertical = 0
	_options_scroll.scroll_vertical = 0


func _select_seat(id: int) -> void:
	if _mode() != FormalMatchConfigScript.PLAY_COMMAND or id < 0 or id >= _faction_option.item_count:
		return
	_faction_option.select(id)
	_sync_seats()


func _sync_seats() -> void:
	if _seats.is_empty() or _summary == null:
		return
	var map_id := _selected_map_id()
	var count := MapRules.faction_count(map_id)
	var command := _mode() == FormalMatchConfigScript.PLAY_COMMAND
	var me := _faction_option.selected if command else -1
	_commander_row.visible = command
	var personal := _callsign.text.strip_edges() if command else ""
	if command and personal.is_empty():
		personal = FormalMatchConfigScript.DEFAULT_CALLSIGN
	_start.text = ["开始观战", "开始指挥", "运行实验"][_mode_option.selected] + "   ▶"
	var seven := map_id == MapRules.CENTRAL_CITADEL
	_scenarios.visible = not _focused and command and (map_id == MapRules.HEXAGON_6 or seven)
	for button in _scenarios.get_children():
		if button.name == "Variant_":
			button.text = "中央孤城" if seven else "经典征服"
		else:
			button.visible = (button.name == "Variant_court") == seven
		button.set_pressed_no_signal(button.name == "Variant_" + _scenario)
	if _scenarios.visible or not _scenario.is_empty():
		_start.text = "指挥 · " + VARIANTS[_scenario] + "   ▶"
	_drill.visible = command and map_id == MapRules.BRIDGEHEADS
	_map_preview.mark_seat(me)
	_grid_option.disabled = _grid_option.item_count == 1
	if _scenario == "court":
		map_id = MapRules.ROYAL_COURT
	_training_button.visible = command and _scenario == "court"
	_court_ai.get_parent().visible = _training_button.visible
	_draft_button.visible = _training_button.visible
	_trial_button.visible = _training_button.visible
	_series_button.visible = _training_button.visible
	if _training_button.visible:
		var build: Dictionary = _profile.build
		var free: int = _profile.budget - Build.spent(build)
		_training_button.text = ("专长加点  +%d" % free if free else Build.title(build)) + "  /  " + Build.STYLES[build.style] + "  ▸"
		if build.has("evolved"):
			_training_button.text = Build.EVOLUTIONS[Build.active(build)] + "  /  " + Build.STYLES[build.style] + "  ▸"
	_preview_title.text = MapRules.display_name(map_id)
	if _scenario == "throne":
		_preview_title.text = "中央王座   ·   双重城门"
	elif _scenario == "capitals":
		_preview_title.text = "双都暗战   ·   保护己方首都"
	if _focused:
		if _scenario == "court":
			_map_rules_label.text = "每座门楼夺下 5 格即占领。\n王城陷落时，存活且控制两门的野心家独胜。"
		elif map_id == MapRules.BRIDGEHEADS:
			_preview_title.text = "八方外交   ·   八方飞地"
		elif map_id == MapRules.CLASSIC_PLAINS:
			_preview_title.text = "四方入门   ·   经典平原"
	_options_box.get_child(0).text = "点选阵营或图中炮位" if command else ("实验室配置" if _mode_option.selected == 2 else "全员 AI 观战")
	for id in _mode_tabs:
		_mode_tabs[id].set_pressed_no_signal(id == _mode_option.selected)
	for i in _seats.size():
		var btn := _seats[i]
		btn.visible = i < count
		if i >= count:
			continue
		var color: Color = _map_preview.preview_color(i)
		var active := i == me
		var frame := NeutralThemeScript.card_style(ACCENT if active else color.darkened(0.2))
		frame.bg_color = color.darkened(0.44 if active else 0.77)
		frame.border_width_left = 6
		frame.set_corner_radius_all(4)
		btn.add_theme_stylebox_override("normal", frame)
		var lit := frame.duplicate() as StyleBoxFlat
		lit.bg_color = color.darkened(0.38)
		btn.add_theme_stylebox_override("hover", lit)
		btn.text = ("◆  " if active else "") + (_faction_row_label(map_id, i) if not MapRules.faction_setup(map_id).is_empty() else _seat_name(i))
		if _scenario == "capitals":
			btn.text += " · 首都" if i in [0, 3] else " · 暗卫"
		if _scenario == "court":
			btn.text += " · 君主" if i == 0 else " · 暗位"
		var nickname := FormalMatchConfigScript.commander_name(_seat_name(i, true), i, me, personal)
		if _scenario not in ["capitals", "court"] and MapRules.faction_setup(map_id).is_empty():
			btn.text += " · " + nickname.left(2)
		btn.tooltip_text = _seat_name(i) + " · 指挥官 " + nickname
	var role := _seats[me].text if command else _mode_option.get_item_text(_mode_option.selected)
	_summary.add_theme_color_override("font_color", _map_preview.preview_color(me).lightened(0.5) if command else ACCENT)
	_summary.text = "%s    /    %s    /    %d 方    ·    %s" % [role, MapRules.display_name(map_id), count, "动态战争" if _map_option.disabled else "标准战争"]
	if _focused and not _scenario.is_empty():
		_summary.text = role + "   /   " + VARIANTS[_scenario]
	elif _scenarios.visible:
		_summary.text = role + ("   /   七方" if seven else "   /   六方争霸")
	if FormalMatchConfigScript.can_preload(map_id, _mode()):
		var bonus := Build.opening_bonus(_profile.build) if _training_button.visible else 0
		_summary.text += "   ·   装填 %d 火力" % (FormalMatchConfigScript.OPENING_FIRE + bonus)
	if _seed_edit != null and int(_seed_edit.text) < 0 and _main.get("selected_palette_name") == "默认随机":
		_summary.text += "    ·    负种子开局随机配色"


static func paint_action(button: Button) -> void:
	NeutralThemeScript.apply_button(button, 17, true)
	const ActionSkin = preload("res://scripts/ui/CommandSkin.gd")
	if ActionSkin.enabled():
		ActionSkin.dress(button, ActionSkin.Kind.PRIMARY)
		return
	for state in ["normal", "hover", "pressed"]:
		var frame := NeutralThemeScript.card_style(Color("#ffe0a1"))
		frame.set_corner_radius_all(5)
		frame.bg_color = {"normal": Color("#ddb872"), "hover": Color("#f6d58e"), "pressed": Color("#bc9050")}[state]
		button.add_theme_stylebox_override(state, frame)
		button.add_theme_color_override("font_color" if state == "normal" else "font_" + state + "_color", Color("#101c29"))


func _build() -> void:
	var shade := ColorRect.new()
	shade.color = Color(0.05, 0.07, 0.095, 0.76)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(shade)

	var panel := PanelContainer.new()
	_panel = panel
	var style := NeutralThemeScript.panel_style(true, 9, 20)
	style.bg_color = Color("#101c29")
	style.border_color = Color("#75644b")
	style.shadow_size = 18
	panel.add_theme_stylebox_override("panel", style)
	add_child(panel)

	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 14)
	panel.add_child(outer)
	_header = BoxContainer.new()
	outer.add_child(_header)
	var title := Label.new()
	title.text = "战场部署"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 26)
	_header.add_child(title)
	_header.add_child(_draft_button)
	_draft_button.name = "CourtDraft"
	_draft_button.custom_minimum_size.y = 38
	_draft_button.tooltip_text = "免费选择一张本局锦囊。更换种子会重新发牌，负数种子将在抽取时随机确定。"
	_draft_button.pressed.connect(_open_draft)
	_header.add_child(_training_button)
	_training_button.name = "CourtTraining"
	_training_button.custom_minimum_size.y = 38
	_training_button.tooltip_text = Build.summary(_profile) + "\n完赛 +20 功勋和 5 军资，胜利、持门各另加 10 和 2。点此研修三阶。"
	_training_button.pressed.connect(func():
		_panel.hide()
		_training.card = _card
		_training.card_changed = false
		_training.seed_value = int(_seed_edit.text.strip_edges()) if _seed_edit.text.strip_edges().is_valid_int() else -1
		_training.edit(_profile.build, _profile.budget, _profile.merit, _profile, _faction_option.selected)
	)
	_header.add_child(_commander_row)
	var caption := Label.new()
	caption.text = "指挥官"
	caption.add_theme_font_size_override("font_size", 16)
	_commander_row.add_child(caption)
	_callsign.name = "CommanderName"
	_callsign.max_length = 4
	_callsign.custom_minimum_size = Vector2(116, 36)
	_callsign.add_theme_stylebox_override("normal", NeutralThemeScript.card_style())
	_callsign.add_theme_stylebox_override("focus", NeutralThemeScript.card_style(ACCENT))
	_callsign.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_callsign.tooltip_text = "点击改名 · 1 至 4 个汉字、字母或数字。弹珠仓显示前两字，开战后记住。"
	_callsign.placeholder_text = FormalMatchConfigScript.DEFAULT_CALLSIGN
	var prefs := ConfigFile.new()
	if prefs.load(CALLSIGN_PATH) == OK:
		var saved = prefs.get_value("player", "name", "")
		if FormalMatchConfigScript.valid_callsign(saved):
			_callsign.text = saved
	if _callsign.text.is_empty():
		_callsign.text = FormalMatchConfigScript.DEFAULT_CALLSIGN
	_callsign.select_all_on_focus = true
	_callsign.text_changed.connect(func(_text): _sync_seats())
	_commander_row.add_child(_callsign)
	_header.add_theme_constant_override("separation", 18)
	_modes = HBoxContainer.new()
	_header.add_child(_modes)
	for i in [1, 0, 2]:
		var tab := Button.new()
		tab.text = ["战争观战", "策略指挥", "战争实验室"][i]
		tab.custom_minimum_size = Vector2(94, 38)
		tab.toggle_mode = true
		tab.pressed.connect(_set_mode.bind(i))
		_modes.add_child(tab)
		_mode_tabs[i] = tab
	outer.add_child(HSeparator.new())
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(_scroll)
	_columns = GridContainer.new()
	_columns.add_theme_constant_override("h_separation", 24)
	_columns.add_theme_constant_override("v_separation", 18)
	_columns.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_columns)
	_gallery_box = _column("选择战场")
	var preview_box := _column("")
	_preview_title = preview_box.get_child(0)
	_preview_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	preview_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_options_scroll = ScrollContainer.new()
	_options_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_options_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_columns.add_child(_options_scroll)
	_options_box = _column("选择阵营", _options_scroll)
	_options_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var box := _options_box
	var mode_row := HBoxContainer.new()
	mode_row.hide()
	box.add_child(mode_row)
	_mode_option = OptionButton.new()
	_mode_option.add_item("战争观战", 0)
	_mode_option.add_item("策略指挥", 1)
	_mode_option.add_item("战争实验室", 2)
	_mode_option.select(1)
	_mode_option.item_selected.connect(func(_index): _refresh_visibility())
	_mode_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mode_row.add_child(_mode_option)

	_faction_row = HBoxContainer.new()
	_faction_row.add_child(_label("你的阵营"))
	_faction_option = OptionButton.new()
	for faction in range(4):
		_faction_option.add_item(_seat_name(faction, true), faction)
	_faction_option.select(0)
	_faction_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_faction_row.add_child(_faction_option)
	_rebuild_faction_options(MapRules.faction_count(MapRules.CLASSIC_PLAINS), MapRules.CLASSIC_PLAINS)
	_faction_option.hide()
	_faction_row.get_child(0).hide()
	_seat_grid = GridContainer.new()
	_seat_grid.columns = 2
	_seat_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_seat_grid.add_theme_constant_override("h_separation", 7)
	_seat_grid.add_theme_constant_override("v_separation", 7)
	_faction_row.add_child(_seat_grid)
	for id in 8:
		var seat_button := Button.new()
		seat_button.custom_minimum_size.y = 38
		seat_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		seat_button.pressed.connect(_select_seat.bind(id))
		_seat_grid.add_child(seat_button)
		_seats.append(seat_button)
	box.add_child(_faction_row)

	var map_row := HBoxContainer.new()
	map_row.add_child(_label("战场"))
	_map_option = OptionButton.new()
	_map_ids = MapRules.formal_map_ids()
	for index in range(_map_ids.size()):
		_map_option.add_item(MapRules.display_name(_map_ids[index]), index)
	_map_option.select(0)
	_map_option.item_selected.connect(_on_map_selected)
	_map_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	map_row.add_child(_map_option)
	map_row.hide()
	box.add_child(map_row)
	_gallery = _build_gallery()
	_gallery_box.add_child(_gallery)
	_maze_button = Button.new()
	_maze_button.toggle_mode = true
	_maze_button.pressed.connect(_open_maze)
	_gallery_box.add_child(_maze_button)

	_map_preview = MapPreviewScript.new()
	_map_preview.seat_selected.connect(_select_seat)
	preview_box.add_child(_map_preview)
	_map_tip = Label.new()
	_map_tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_map_tip.add_theme_font_size_override("font_size", 16)
	_map_tip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	preview_box.add_child(_map_tip)
	_map_rules_label = Label.new()
	_map_rules_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_map_rules_label.add_theme_font_size_override("font_size", 15)
	box.add_child(_map_rules_label)
	box.add_child(HSeparator.new())

	_advanced_toggle = Button.new()
	_advanced_toggle.name = "AdvancedOptionsToggle"
	_advanced_toggle.text = "高级选项 ▸"
	_advanced_toggle.tooltip_text = "战争规则、胜利条件、种子、存档槽"
	_advanced_toggle.pressed.connect(_toggle_advanced_options)
	NeutralThemeScript.apply_button(_advanced_toggle, 13)
	box.add_child(_advanced_toggle)
	_advanced_box = VBoxContainer.new()
	_advanced_box.name = "AdvancedOptions"
	_advanced_box.add_theme_constant_override("separation", 8)
	_advanced_box.visible = _advanced_expanded
	box.add_child(_advanced_box)

	var rule_row := HBoxContainer.new()
	rule_row.add_child(_label("战争规则"))
	_rule_option = OptionButton.new()
	_rule_option.add_item("标准战争", 0)
	_rule_option.add_item("动态战争", 1)
	_rule_option.select(0)
	_rule_option.item_selected.connect(func(_index): _refresh_rule_visibility())
	rule_row.add_child(_rule_option)
	_advanced_box.add_child(rule_row)
	_event_row = HBoxContainer.new()
	_event_row.add_child(_label("全局事件"))
	_event_option = OptionButton.new()
	_event_option.add_item("随机抽取")
	_event_option.set_item_metadata(0, "")
	for entry in [
		["全民工业化    04:30", FormalMatchConfigScript.EVENT_INDUSTRIALIZATION],
		["中央崩塌    06:00", FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE],
		["引力透镜    06:00–06:45", FormalMatchConfigScript.EVENT_GRAVITY_LENS],
	]:
		_event_option.add_item(entry[0])
		_event_option.set_item_metadata(_event_option.item_count - 1, entry[1])
	_event_option.item_selected.connect(func(_index): _refresh_rule_visibility())
	_event_row.add_child(_event_option)
	_advanced_box.add_child(_event_row)
	_rule_hint = Label.new()
	_rule_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_rule_hint.add_theme_font_size_override("font_size", 14)
	_rule_hint.add_theme_color_override("font_color", NeutralThemeScript.TEXT_MUTED)
	_advanced_box.add_child(_rule_hint)

	var grid_row := HBoxContainer.new()
	grid_row.add_child(_label("地图尺寸"))
	_grid_option = OptionButton.new()
	_rebuild_grid_options(MapRules.CLASSIC_PLAINS)
	_grid_option.item_selected.connect(func(_index): _refresh_map_preview())
	grid_row.add_child(_grid_option)
	_grid_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(grid_row)
	box.move_child(grid_row, _advanced_toggle.get_index())

	# F3 fire aggregation gear is a match-start rule: chosen here, locked once
	# the match begins; old saves keep their recorded gear.
	var aggregation_row := HBoxContainer.new()
	aggregation_row.add_child(_label("火力聚合"))
	_aggregation_option = OptionButton.new()
	for weight in GameConfig.FIRE_AGGREGATION_WEIGHTS:
		var label: String = "×%d（不聚合）" % weight if weight == 1 else "×%d  每弹 %d 点" % [weight, weight]
		_aggregation_option.add_item(label, int(weight))
	_aggregation_option.select(0)
	_aggregation_option.tooltip_text = "每枚炮弹携带的逻辑火力；逻辑火力总量不变，开局后锁定"
	_aggregation_option.item_selected.connect(_on_aggregation_selected)
	_apply_recommended_aggregation(MapRules.faction_count(MapRules.CLASSIC_PLAINS))
	aggregation_row.add_child(_aggregation_option)
	_aggregation_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(aggregation_row)
	box.move_child(aggregation_row, _advanced_toggle.get_index())
	var difficulty := HBoxContainer.new()
	difficulty.add_child(_label("王城难度"))
	_court_ai = OptionButton.new()
	_court_ai.name = "CourtAI"
	_court_ai.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_court_ai.add_item("入门 · 放慢集火")
	_court_ai.add_item("标准 · 自由应战")
	_court_ai.add_item("谋略 · 协同与牵制")
	_court_ai.select(1)
	_court_ai.tooltip_text = "只改变电脑的决策，双方的炮塔耐久、火力和装填规则不变"
	difficulty.add_child(_court_ai)
	box.add_child(difficulty)
	box.move_child(difficulty, _advanced_toggle.get_index())

	var win_row := HBoxContainer.new()
	win_row.add_child(_label("胜利条件"))
	_win_option = OptionButton.new()
	_win_option.add_item("基础歼灭", 0)
	_win_option.add_item("限时模式", 1)
	_win_option.select(0)
	_win_option.item_selected.connect(func(_index): _refresh_visibility())
	win_row.add_child(_win_option)
	_advanced_box.add_child(win_row)

	_minutes_row = HBoxContainer.new()
	_minutes_row.add_child(_label("限时时长"))
	_minutes_spin = SpinBox.new()
	_minutes_spin.min_value = GameConfig.TIMED_MODE_MIN_MINUTES
	_minutes_spin.max_value = GameConfig.TIMED_MODE_MAX_MINUTES
	_minutes_spin.value = 15
	_minutes_spin.value_changed.connect(func(_value): _refresh_map_preview())
	_minutes_row.add_child(_minutes_spin)
	_advanced_box.add_child(_minutes_row)

	var seed_row := HBoxContainer.new()
	seed_row.add_child(_label("种子"))
	_seed_edit = LineEdit.new()
	_seed_edit.text = str(random_setup_seed())
	_seed_edit.custom_minimum_size = Vector2(160, 0)
	seed_row.add_child(_seed_edit)
	var random_seed := Button.new()
	random_seed.text = "随机"
	random_seed.pressed.connect(func():
		_seed_edit.text = str(random_setup_seed())
		_refresh_palette(_seed_edit.text)
	)
	seed_row.add_child(random_seed)
	_advanced_box.add_child(seed_row)

	var slot_row := HBoxContainer.new()
	slot_row.add_child(_label("存档槽"))
	_slot_option = OptionButton.new()
	for slot in range(1, 6):
		var suffix := "（已占用）" if _main._has_save_file(slot) else "（空）"
		_slot_option.add_item("槽 %d %s" % [slot, suffix], slot)
	_slot_option.select(clampi(int(_main.selected_save_slot), 1, 5) - 1)
	_slot_option.item_selected.connect(func(_index): _overwrite_confirmed = false)
	slot_row.add_child(_slot_option)
	_advanced_box.add_child(slot_row)

	_lab_box = VBoxContainer.new()
	_lab_box.add_theme_constant_override("separation", 2)
	box.add_child(_lab_box)
	_rebuild_lab_rows(MapRules.faction_count(MapRules.CLASSIC_PLAINS), MapRules.CLASSIC_PLAINS)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 12)
	_status.add_theme_color_override("font_color", NeutralThemeScript.DANGER)
	box.add_child(_status)

	outer.add_child(HSeparator.new())
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 14)
	var back := Button.new()
	back.name = "BackToMenu"
	back.text = "返回菜单"
	back.custom_minimum_size = Vector2(86, 42)
	back.pressed.connect(func(): _main._close_formal_setup())
	actions.add_child(back)
	_summary = Label.new()
	_summary.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_summary.add_theme_font_size_override("font_size", 15)
	_summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_child(_summary)
	_drill.text = "合围演练  ·  一号位"
	_drill.tooltip_text = "独立演练 · 固定一号位，与三号位夹击耐久仅剩 12 的二号位。沿用所选存档槽。"
	_drill.pressed.connect(_on_drill)
	actions.add_child(_drill)
	for button in [_trial_button,_series_button]:
		var series: bool = button == _series_button
		button.text = "短线远征" if series else "残局挑战"
		if not series:
			button.tooltip_text = "双门坚守 / 军械对决 / 赏金撤离"
		button.custom_minimum_size = Vector2(114,44)
		NeutralThemeScript.apply_button(button,17,true)
		button.pressed.connect(_open_trial.bind(series))
		actions.add_child(button)
	actions.add_child(_scenarios)
	for key in VARIANTS:
		var tab := Button.new()
		tab.name = "Variant_" + key
		tab.text = VARIANTS[key]
		tab.custom_minimum_size = Vector2(96, 42)
		tab.toggle_mode = true
		tab.add_theme_font_size_override("font_size", 17)
		tab.add_theme_color_override("font_pressed_color", ACCENT)
		tab.add_theme_stylebox_override("pressed", NeutralThemeScript.card_style(ACCENT))
		tab.pressed.connect(_choose_scenario.bind(key))
		_scenarios.add_child(tab)
	_start = Button.new()
	_start.name = "StartBattle"
	_start.custom_minimum_size.y = 44
	_start.pressed.connect(_on_start)
	actions.add_child(_start)
	actions.alignment = BoxContainer.ALIGNMENT_END
	outer.add_child(actions)

	_overwrite_dialog = ConfirmationDialog.new()
	_overwrite_dialog.dialog_text = "目标存档槽已有存档，确认覆盖？"
	_overwrite_dialog.title = "覆盖存档"
	_overwrite_dialog.confirmed.connect(_on_overwrite_confirmed)
	add_child(_overwrite_dialog)
	_apply_neutral_style(panel)
	NeutralThemeScript.apply_button(_training_button, 16, true)
	_training_button.add_theme_color_override("font_color", Color("#9be6d6"))
	add_child(_training)
	_training.setup()
	if OS.get_environment("BALLWAR_COURT_STUDY") == "1" and _main.has_method("court_surface") and not _main.is_mobile_layout:
		_training.set_surface(_main.court_surface())
		_main.court_surface_changed.connect(_training.set_surface)
		_training.style_actions()
	_training.researched.connect(func(stats):
		var plan = _profile.build
		_profile = stats
		_profile.build = plan
		_training_button.tooltip_text = Build.summary(stats)
	)
	_training.applied.connect(func(build):
		_profile.build = build
		if _training.card_changed:
			_equip(_training.card)
		_sync_seats())
	_training.hidden.connect(func(): _panel.show())
	NeutralThemeScript.apply_button(_draft_button, 16)
	_draft_button.add_theme_color_override("font_color", Color("#ffda99"))
	add_child(_draft)
	_draft.setup()
	paint_action(_draft.confirm)
	_draft.equipped.connect(_equip)
	_draft.hidden.connect(func(): _panel.show())
	paint_action(_start)
	refit(_logical_view_size())


func _open_trial(series: bool) -> void:
	if is_instance_valid(_trial_panel) and _trial_panel.visible:
		return
	_trial_panel = preload("res://scripts/ui/CourtTrialPanel.gd").new()
	add_child(_trial_panel)
	_trial_panel.open(_main,null,series)


func close_subpage() -> bool:
	if is_instance_valid(_trial_panel) and _trial_panel.visible:
		_trial_panel._leave()
		return true
	if is_instance_valid(_overwrite_dialog) and _overwrite_dialog.visible:
		_overwrite_dialog.hide()
		return true
	if _training.visible:
		_training._back()
		return true
	if _draft.visible:
		_draft.hide()
		return true
	return false


func _open_draft() -> void:
	var value := int(_seed_edit.text.strip_edges())
	if value < 0:
		value = random_setup_seed()
		_seed_edit.text = str(value)
		_refresh_palette(_seed_edit.text)
	_panel.hide()
	_draft.edit(value, _card)


func _equip(id: int) -> void:
	_card = id
	_card_seed = int(_seed_edit.text.strip_edges()) if id >= 0 else -1
	_draft_button.text = "锦囊 · " + Cards.CARDS[id][0] + "  ▸" if id >= 0 else "抽锦囊  三选一  ▸"


func _toggle_advanced_options() -> void:
	_advanced_expanded = not _advanced_expanded
	if _advanced_box != null and is_instance_valid(_advanced_box):
		_advanced_box.visible = _advanced_expanded
		if _advanced_expanded:
			_reveal_advanced()
		else:
			_scroll.scroll_vertical = 0
			_options_scroll.scroll_vertical = 0
	if _advanced_toggle != null and is_instance_valid(_advanced_toggle):
		_advanced_toggle.text = ("种子与存档槽" if _focused else "高级选项") + (" ▾" if _advanced_expanded else " ▸")


func _reveal_advanced() -> void:
	# Scroll only after the container has measured the newly visible rows.
	await get_tree().process_frame
	if is_inside_tree() and _advanced_expanded:
		var scroller := _options_scroll if _columns.columns == 3 else _scroll
		scroller.ensure_control_visible(_advanced_box)


func _apply_neutral_style(node: Node) -> void:
	if node is Button:
		NeutralThemeScript.apply_button(node as Button, 15)
	elif node is Label:
		var lbl: Label = node as Label
		if lbl == _status:
			lbl.add_theme_color_override("font_color", NeutralThemeScript.DANGER)
		else:
			lbl.add_theme_color_override("font_color", NeutralThemeScript.TEXT if lbl.get_theme_font_size("font_size") >= 14 else NeutralThemeScript.TEXT_MUTED)
	elif node is OptionButton:
		var opt: OptionButton = node as OptionButton
		opt.add_theme_font_size_override("font_size", 15)
		opt.add_theme_color_override("font_color", NeutralThemeScript.TEXT)
	elif node is LineEdit:
		var le: LineEdit = node as LineEdit
		le.add_theme_font_size_override("font_size", 15)
		le.add_theme_color_override("font_color", NeutralThemeScript.TEXT)
	for child in node.get_children():
		_apply_neutral_style(child)


func _label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.custom_minimum_size = Vector2(92, 0)
	label.add_theme_color_override("font_color", NeutralThemeScript.TEXT_MUTED)
	return label


func _mode() -> String:
	match _mode_option.selected:
		0:
			return FormalMatchConfigScript.PLAY_SPECTATE
		2:
			return FormalMatchConfigScript.PLAY_LAB
	return FormalMatchConfigScript.PLAY_COMMAND


func _refresh_visibility() -> void:
	var mode: String = _mode()
	_sync_lab_map()
	_faction_row.visible = mode == FormalMatchConfigScript.PLAY_COMMAND
	_lab_box.visible = mode == FormalMatchConfigScript.PLAY_LAB
	# Keep the eight controller rows together. The central map retains its briefing.
	_options_box.add_theme_constant_override("separation", 5 if _lab_box.visible else 11)
	_seed_edit.editable = true
	_grid_option.disabled = false
	if mode != FormalMatchConfigScript.PLAY_LAB:
		_win_option.select(0)
		_win_option.disabled = true
	else:
		_win_option.disabled = false
	_minutes_row.visible = mode == FormalMatchConfigScript.PLAY_LAB and _win_option.selected == 1
	_minutes_spin.editable = _minutes_row.visible
	_refresh_rule_visibility()


func _rule() -> String:
	return FormalMatchConfigScript.RULE_DYNAMIC if _rule_option.selected == 1 else FormalMatchConfigScript.RULE_STANDARD


func _refresh_rule_visibility() -> void:
	if _rule_option == null:
		return
	var dynamic: bool = _rule() == FormalMatchConfigScript.RULE_DYNAMIC
	_event_row.visible = dynamic and _mode() == FormalMatchConfigScript.PLAY_LAB
	if not _event_row.visible:
		_event_option.select(0)
	if _rule_hint != null:
		_rule_hint.text = "经典平原 · 三种事件等概率：全民工业化 04:30 / 中央崩塌 06:00 / 引力透镜 06:00–06:45；开局确定，预告时揭晓" if dynamic \
			else "保留既有局部随机事件；不启用全局阶段事件"
	if _map_option != null:
		if _event_row.visible and _event_option.selected > 0:
			_rule_hint.text = "经典平原 · 实验室指定事件，开局公开。若提前结束对局，事件不会发生。"
		if dynamic and _selected_map_id() != MapRules.CLASSIC_PLAINS:
			var classic_index: int = _map_ids.find(MapRules.CLASSIC_PLAINS)
			if classic_index >= 0:
				_map_option.select(classic_index)
				_apply_map_selection()
		_map_option.disabled = dynamic
	_refresh_map_preview()


static func random_setup_seed() -> int:
	return int(Time.get_unix_time_from_system() * 1000.0) ^ randi()


func _on_drill() -> void:
	var controllers := []
	var traits := []
	for f in 8:
		controllers.append(int(FactionAIState.Controller.HUMAN if f == 0 else FactionAIState.Controller.AI))
		traits.append(f % 4)
	var slot := _slot_option.get_selected_id()
	var config := FormalMatchConfigScript.make("command", 0, controllers, traits, 20505,
		MapRules.default_grid_size(MapRules.BRIDGEHEADS), "elimination", 15, 0,
		int(FactionAIState.PROFILE_VERSION), slot, false, MapRules.BRIDGEHEADS)
	config["fire_aggregation_weight"] = 1
	config["drill"] = true
	if _main._has_save_file(slot):
		_pending_config = config
		_overwrite_dialog.popup_centered()
	else:
		_start_with_config(config)


func start_quick(slot: int) -> void:
	_slot_option.select(_slot_option.get_item_index(slot))
	if _scenario == "court":
		_court_ai.select(Court.STRATEGIC)
	_on_start()


func _on_start() -> void:
	var mode: String = _mode()
	var rule_preset: String = _rule()
	var dynamic: bool = rule_preset == FormalMatchConfigScript.RULE_DYNAMIC
	var map_id: String = MapRules.CLASSIC_PLAINS if dynamic \
		else (_map_ids[_map_option.selected] if not _map_ids.is_empty() else MapRules.CLASSIC_PLAINS)
	if _scenario == "throne":
		map_id = MapRules.THRONE
	elif _scenario == "court":
		map_id = MapRules.ROYAL_COURT
	var faction_count: int = MapRules.faction_count(map_id)
	var controllers: Array = []
	var personalities: Array = []
	for faction in range(faction_count):
		controllers.append(int(FactionAIState.Controller.AI))
		personalities.append(faction % 4)
	var human_faction: int = -1
	if mode == FormalMatchConfigScript.PLAY_SPECTATE:
		human_faction = -1
	elif mode == FormalMatchConfigScript.PLAY_COMMAND:
		human_faction = clampi(_faction_option.get_selected_id(), 0, faction_count - 1)
		controllers[human_faction] = int(FactionAIState.Controller.HUMAN)
	else:
		human_faction = -1
		for faction in range(faction_count):
			if faction < _controller_options.size():
				controllers[faction] = _controller_options[faction].get_selected_id()
			if faction < _personality_options.size():
				personalities[faction] = _personality_options[faction].get_selected_id()
			if int(controllers[faction]) == int(FactionAIState.Controller.HUMAN) and human_faction < 0:
				human_faction = faction
	var observed: int = human_faction if human_faction >= 0 else 0
	var grid: int = _grid_option.get_selected_id()
	var win_condition: String = FormalMatchConfigScript.WIN_ELIMINATION
	var minutes: int = 15
	if mode == FormalMatchConfigScript.PLAY_LAB and _win_option.selected == 1:
		win_condition = FormalMatchConfigScript.WIN_TIME_LIMIT
		minutes = int(_minutes_spin.value)
	var seed_text: String = _seed_edit.text.strip_edges()
	if not seed_text.is_valid_int():
		_status.text = "种子必须是整数"
		return
	var slot: int = _slot_option.get_selected_id()
	var territory_rule: String = MapRules.TERRITORY_CLASSIC
	# G5-E4-C: a dynamic match starts unresolved. Main.start_formal_match() draws
	# the single event from the seed before the config is validated.
	var event_id: String = ""
	var config := FormalMatchConfigScript.make(
		mode,
		human_faction,
		controllers,
		personalities,
		int(seed_text),
		grid,
		win_condition,
		minutes,
		observed,
		int(FactionAIState.PROFILE_VERSION),
		slot,
		_overwrite_confirmed,
		map_id,
		MapRules.DEFAULT_VERSION,
		territory_rule,
		rule_preset,
		event_id
	)
	if dynamic and mode == FormalMatchConfigScript.PLAY_LAB and _event_option.selected > 0:
		config = FormalMatchConfigScript.choose_lab_event(config, _event_option.get_selected_metadata())
	if _scenario != "":
		config["scenario"] = _scenario
	if FormalMatchConfigScript.can_preload(map_id, mode):
		config.opening_volley = true
	if _scenario == "court":
		if not Build.can_equip(_profile.build, Build.profile()):
			_status.text = "专长档案已变更，请重新部署"
			return
		config.training = _profile.build.duplicate(true)
		config.career_id = Build.new_run()
		if _court_ai.selected != 1:
			config.court_ai = _court_ai.selected
		if _card >= 0 and _card_seed == int(seed_text):
			config.stratagem = _card
			if _card in Cards.TRIAL:
				config.trial_cards = true
	config["fire_aggregation_weight"] = _aggregation_option.get_selected_id()
	if _main._has_save_file(slot) and not _overwrite_confirmed:
		_pending_config = config
		_overwrite_dialog.popup_centered()
		return
	_start_with_config(config)


func _on_overwrite_confirmed() -> void:
	_overwrite_confirmed = true
	if _pending_config.is_empty():
		return
	_pending_config["overwrite_confirmed"] = true
	var config: Dictionary = _pending_config.duplicate(true)
	_pending_config.clear()
	_start_with_config(config)


func _start_with_config(config: Dictionary) -> void:
	var drill := config.erase("drill")
	if config.play_mode == FormalMatchConfigScript.PLAY_COMMAND:
		var chosen := _callsign.text.strip_edges()
		if chosen.is_empty():
			chosen = FormalMatchConfigScript.DEFAULT_CALLSIGN
		if not FormalMatchConfigScript.valid_callsign(chosen):
			_status.text = "指挥官名限 1 至 4 个汉字、字母或数字"
			_callsign.grab_focus()
			return
		config.callsign = chosen
	if not _main._start_formal_from_setup(config):
		_status.text = "启动失败：配置不合法或对局初始化失败"
		return
	if config.has("callsign"):
		if config.has("training"):
			Build.store_build(config.training)
		var prefs := ConfigFile.new()
		prefs.set_value("player", "name", config.callsign)
		if prefs.save(CALLSIGN_PATH) != OK:
			push_warning("指挥官名仅在本局生效")
	if drill:
		_main._start_flank_drill()
