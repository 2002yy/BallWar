extends CanvasLayer

# V07-1 player-facing command UI for formal strategy-command and spectate
# matches. Read-only view over Main / DevelopmentState / FireSystem / Diplomacy:
# every action goes through the existing Main entry points and actor checks, no
# combat state or business rule lives here.

const Campaign = preload("res://scripts/AllianceCampaign.gd")
const NeutralThemeScript = preload("res://scripts/ui/NeutralTheme.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

const RESOURCE_TONES := [Color("#f0a075"), Color("#83d1ba"), Color("#e5c88c"), Color("#94c6e9")]
const DIRECTION_LABELS: Array[String] = ["生产", "储备", "建设"]
const DIRECTION_HINTS: Array[String] = [
	"左门翻倍，右门送弹开火。",
	"球落左门得储备，可买球。",
	"球落左门得建材，可建副炮。",
]
const TAB_IDS: Array[String] = ["develop", "military", "diplomacy"]
const TAB_LABELS: Array[String] = ["发展", "军事", "外交"]
const SIDE_WIDTH: float = 294.0
const TOP_BAND: float = 92.0
const BOTTOM_BAND: float = 40.0

var _main = null
var _play_mode: String = ""
var _human_faction: int = -1
var _ui_mode: String = "command"
var _compact: bool = false
var _expanded: bool = false
var _active_tab: String = "develop"
var _info_faction: int = -1
var _elimination_handled: bool = false
var _refresh_timer: float = 0.0
var _view_size: Vector2 = Vector2(1280, 720)

var _root: Control
var _top_left_buttons: HBoxContainer
var _event_button: Button
var _war_review_button: Button
var _debug_button: Button
var _eliminated_notice: Label

var _command_panel: PanelContainer
var _identity_label: Label
var _incoming_btn: Button
var _resource_labels: Dictionary = {}
var _direction_buttons: Array = []
var _direction_hint: Label
var _battery_view: Control
var _court_preview: Node2D
var _battery_state := []
var _battery_heading := Vector2.ZERO
var _tab_buttons: Dictionary = {}
var _tab_boxes: Dictionary = {}
var _action_buttons: Dictionary = {}
var _action_reasons: Dictionary = {}
var _relief_btn: Button
var _relief_pick := {}
var _cycle_relief: Button
var _relief_options: Array[Dictionary] = []
var _aid_row: HBoxContainer
var _aid_buttons: Array[Button] = []
var _counter_btn: Button
var _campaign_row: HBoxContainer
var _pact_controls: VBoxContainer
var _pact_buttons := {}
var _foe_choice: OptionButton
var _price_choice: OptionButton
var _reply := ""
var _offer_cells: Array = []
var _pressed_quote: Array = []
var _diplomacy_target: OptionButton
var _diplomacy_propose_btn: Button
var _diplomacy_accept_btn: Button
var _diplomacy_reject_btn: Button
var _diplomacy_betray_btn: Button
var _diplomacy_terms_label: Label
var _diplomacy_summary_label: Label
var _fire_gear_label: Label

var _quick_bar: PanelContainer
var _court_dock: Control
var _field_desk: Control
var _quick_identity: Label
var _quick_resources: Label
var _quick_direction_buttons: Array = []
var _quick_incoming_btn: Button
var _quick_expand_btn: Button
var _quick_event_label: Label
var _field_hint: Label

var settlement = preload("res://scripts/ui/SettlementPanel.gd").new()
var command_signals = preload("res://scripts/ui/CommandSignals.gd").new()
var joint_banner = preload("res://scripts/ui/JointBanner.gd").new()
var field_orders = preload("res://scripts/ui/FieldDiplomacy.gd").new()
var _faction_popup: PanelContainer
var _popup_title: Label
var _popup_body: Label
var _popup_observe_btn: Button
var _popup_close_btn: Button


func setup(main) -> void:
	_main = main
	layer = 2
	_play_mode = str(_main.runtime.formal_config.get("play_mode", FormalMatchConfigScript.PLAY_COMMAND))
	_ui_mode = "spectate" if _play_mode == FormalMatchConfigScript.PLAY_SPECTATE else "command"
	_human_faction = int(_main.runtime.human_faction)
	_build()
	_root.add_child(joint_banner)
	joint_banner.setup(self)
	_root.add_child(command_signals)
	command_signals.setup(self)
	_root.add_child(settlement)
	settlement.setup(self)
	_root.add_child(field_orders)
	field_orders.setup(self)
	if main.runtime.current_layout.has("field_edge"):
		_field_desk = preload("res://scripts/ui/FieldDesk.gd").new()
		_root.add_child(_field_desk)
		_field_desk.setup(self)
	refit(_main._view_size)
	_refresh()
	set_process(true)


func _ff() -> int:
	if _main == null or not is_instance_valid(_main) or _main.runtime == null:
		return -1
	var fc: int = int(_main.runtime.faction_count)
	if _human_faction >= 0 and _human_faction < fc:
		return _human_faction
	for f in range(fc):
		if int(_main.runtime.ai_state.controller_kind[f]) == int(FactionAIState.Controller.HUMAN):
			return f
	return -1


func _faction_name(fid: int) -> String:
	if _main == null or _main.runtime == null or fid < 0:
		return "—"
	var map_id: String = str(_main.runtime.map_id)
	if not MapRules.faction_setup(map_id).is_empty():
		return MapRules.faction_display_name(map_id, fid)
	return GameConfig.faction_name(fid)


func is_compact_layout() -> bool:
	return _compact


func is_expanded() -> bool:
	return _expanded


func current_tab() -> String:
	return _active_tab


func _is_eliminated(f: int) -> bool:
	if _main == null or _main.runtime == null or f < 0:
		return true
	if _main.runtime.turret_roster == null:
		return false
	return _main.runtime.turret_roster.live_ids(f).is_empty()


func _command_live() -> bool:
	return _ui_mode == "command" and _ff() >= 0 and not _is_eliminated(_ff())


func _side_panel_rect(view: Vector2) -> Rect2:
	if _main == null or not is_instance_valid(_main) or not _main.has_method("_player_side_panel_rect"):
		return Rect2()
	return _main._player_side_panel_rect(view)


func refit(view_size: Vector2) -> void:
	_view_size = view_size
	var court: bool = is_instance_valid(_main) and _main.runtime != null and _main.runtime.current_layout.get("court_strip", false)
	var grouped := court or is_instance_valid(_field_desk)
	var short_bar := is_instance_valid(_field_desk) and view_size.y < 768
	var edge: float = _main.runtime.current_layout.court_column.position.x if court else 10.0
	if is_instance_valid(_field_desk):
		edge = _main.runtime.current_layout.field_edge
	var band := LayoutCoordinator.COURT_BAR_EDGE + LayoutCoordinator.COURT_BAR_H if grouped else BOTTOM_BAND
	if short_bar:
		band = 44
	var mobile: bool = is_instance_valid(_main) and _main.is_mobile_layout
	if mobile:
		band = LayoutCoordinator.LEGACY_MOBILE_BOTTOM_RESERVE - 4
	if _root != null and is_instance_valid(_root):
		_root.position = Vector2.ZERO
		_root.size = view_size
	if is_instance_valid(_top_left_buttons):
		var narrow := view_size.x < 1200
		_top_left_buttons.position.x = (10 if court else 7) if narrow else 14
		for btn in [_event_button, _war_review_button, _debug_button]:
			if mobile:
				btn.custom_minimum_size = Vector2(68 if narrow else 80, 48)
				btn.add_theme_font_size_override("font_size", 16)
			else:
				btn.custom_minimum_size.x = 48 if narrow else (56 if grouped else 58)
		_debug_button.visible = not mobile
		_top_left_buttons.reset_size()
		if grouped:
			var limit: float = _main._hud_ref("ui_canvas").top_panel.position.x - _top_left_buttons.size.x - 8
			_top_left_buttons.position.x = clampf(edge, 10, maxf(10, limit))
	var side_rect: Rect2 = _side_panel_rect(view_size)
	_compact = side_rect.size.x <= 0.0
	if _command_panel != null and is_instance_valid(_command_panel):
		if _command_live():
			if not _compact:
				_command_panel.visible = true
				_command_panel.position = side_rect.position
				_command_panel.custom_minimum_size = side_rect.size
				_command_panel.size = side_rect.size
			else:
				_command_panel.visible = _expanded
				if _expanded:
					var w: float = minf(360.0, maxf(280.0, view_size.x - 24.0))
					var inset := 10.0
					if _court_preview != null and _court_preview.visible:
						inset = 5.0
						for rail in _main._chamber_screen_rects():
							w = minf(w, maxf(220, floorf(view_size.x - rail.end.x - 10)))
					var h: float = minf(548.0, maxf(300.0, view_size.y - 132.0))
					var desired := Vector2(w, h)
					_command_panel.position = Vector2(view_size.x - w - inset, view_size.y - band - h - 4.0)
					_command_panel.custom_minimum_size = desired
					_command_panel.size = desired
				else:
					_command_panel.custom_minimum_size = Vector2.ZERO
		else:
			_command_panel.visible = false
			_command_panel.custom_minimum_size = Vector2.ZERO
	if _quick_bar != null and is_instance_valid(_quick_bar):
		_quick_bar.visible = _compact and _command_live()
		if _quick_bar.visible:
			_court_dock.fit(view_size.x, mobile, grouped, short_bar)
			var qdesired := Vector2(maxf(320.0, view_size.x - 2 * edge), LayoutCoordinator.COURT_BAR_H if grouped and not short_bar else 38.0)
			if mobile:
				qdesired.y = band - 4
				for action in _quick_direction_buttons + [_quick_expand_btn, _quick_incoming_btn]:
					action.custom_minimum_size = Vector2(92 if view_size.x >= 1240 else 78, 48)
					action.add_theme_font_size_override("font_size", 17)
			_quick_bar.position = Vector2(edge, view_size.y - band + (0 if grouped else 1))
			_quick_bar.custom_minimum_size = qdesired
			_quick_bar.size = qdesired
		else:
			_quick_bar.custom_minimum_size = Vector2.ZERO
	if _eliminated_notice != null and is_instance_valid(_eliminated_notice):
		_eliminated_notice.position = Vector2(14.0, 6.0)
	# Full event log / compact quick bar never stack on the same 40 px band.
	var hud_canvas = _main._hud_ref("ui_canvas") if _main != null and is_instance_valid(_main) else null
	if hud_canvas != null and is_instance_valid(hud_canvas):
		var hide_feedback_row: bool = _compact and _command_live()
		if hud_canvas.get("event_label") != null and is_instance_valid(hud_canvas.event_label):
			hud_canvas.event_label.visible = not hide_feedback_row
		if hud_canvas.get("fps_label") != null and is_instance_valid(hud_canvas.fps_label):
			var perf_visible: bool = bool(_main.player_settings.get("show_performance_info", false))
			hud_canvas.fps_label.visible = perf_visible and not hide_feedback_row and not _main.is_mobile_layout
		if hud_canvas.get("fps_bg") != null and is_instance_valid(hud_canvas.fps_bg):
			var perf_visible2: bool = bool(_main.player_settings.get("show_performance_info", false))
			hud_canvas.fps_bg.visible = perf_visible2 and not hide_feedback_row and not _main.is_mobile_layout
	_refresh()


func _build() -> void:
	_root = Control.new()
	_root.name = "V071Root"
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.size = _view_size
	add_child(_root)

	_top_left_buttons = HBoxContainer.new()
	_top_left_buttons.name = "TopLeftEntries"
	_top_left_buttons.add_theme_constant_override("separation", 4)
	_top_left_buttons.position = Vector2(14.0, 30.0)
	_root.add_child(_top_left_buttons)
	_event_button = Button.new()
	_event_button.name = "EventLogButton"
	_event_button.text = "事件"
	_event_button.custom_minimum_size = Vector2(58, 28)
	_event_button.tooltip_text = "显示/隐藏完整事件记录"
	_event_button.pressed.connect(_on_event_log_pressed)
	_console_button(_event_button)
	_top_left_buttons.add_child(_event_button)
	_war_review_button = Button.new()
	_war_review_button.name = "WarReviewButton"
	_war_review_button.text = "战报"
	_war_review_button.custom_minimum_size = Vector2(58, 28)
	_war_review_button.tooltip_text = "打开战报与战争回顾"
	_war_review_button.pressed.connect(_on_war_review_pressed)
	_console_button(_war_review_button)
	_top_left_buttons.add_child(_war_review_button)
	_debug_button = Button.new()
	_debug_button.name = "DebugToggleButton"
	_debug_button.text = "调试"
	_debug_button.custom_minimum_size = Vector2(58, 28)
	_debug_button.tooltip_text = "显示/隐藏帧率与运行时调试信息"
	_debug_button.pressed.connect(_on_debug_pressed)
	_console_button(_debug_button)
	_top_left_buttons.add_child(_debug_button)

	_eliminated_notice = Label.new()
	_eliminated_notice.name = "EliminatedNotice"
	_eliminated_notice.text = "你已淘汰 · 自动切换为观战 · 点击顶部阵营查看详情"
	_eliminated_notice.visible = false
	_eliminated_notice.position = Vector2(14.0, 60.0)
	_eliminated_notice.add_theme_font_size_override("font_size", 12)
	_eliminated_notice.add_theme_color_override("font_color", NeutralThemeScript.WARN)
	_root.add_child(_eliminated_notice)

	_build_command_panel()
	_build_quick_bar()
	_build_faction_popup()


# Local finish for the in-match console. Keep theme margins and button hit boxes.
func _console_button(btn: Button, font_size := 14, accent := false) -> void:
	NeutralThemeScript.apply_button(btn, font_size, accent)
	for state in ["normal", "hover", "pressed", "disabled"]:
		var style := btn.get_theme_stylebox(state) as StyleBoxFlat
		style.set_corner_radius_all(8)
		style.border_width_bottom = 2
		style.bg_color = {"normal": Color("#273845"), "hover": Color("#3a5260"),
			"pressed": Color("#d2b47c"), "disabled": Color("#19242e")}[state]
		if state == "pressed":
			style.border_color = Color("#f1d6a2")
		elif state == "disabled":
			style.border_color = Color("#2f404a")
	btn.add_theme_color_override("font_pressed_color", Color("#14222d"))
	btn.add_theme_color_override("font_disabled_color", Color("#bcc9d4"))
	btn.add_theme_stylebox_override("hover_pressed", btn.get_theme_stylebox("pressed"))
	var focus := StyleBoxFlat.new()
	focus.draw_center = false
	focus.set_border_width_all(1)
	focus.set_corner_radius_all(8)
	focus.border_color = Color("#ead29e")
	btn.add_theme_stylebox_override("focus", focus)


func _direction_tint(button: Button, mode: int) -> void:
	var tint: Color = RESOURCE_TONES[mode]
	var selected := button.get_theme_stylebox("pressed") as StyleBoxFlat
	selected.bg_color = tint
	selected.border_color = tint.lightened(0.36)
	button.add_theme_stylebox_override("hover_pressed", selected)
	button.add_theme_color_override("font_hover_pressed_color", Color("#14222d"))
	var idle := button.get_theme_stylebox("normal") as StyleBoxFlat
	idle.border_color = tint.darkened(0.46)


func _resource_mark(card: Control, key: String, tint: Color) -> void:
	var x := card.size.x * 0.5
	card.draw_line(Vector2(6, 1), Vector2(card.size.x - 6, 1), tint, 2)
	if _court_preview != null and _court_preview.visible and card.size.x < 58:
		return
	var p := Vector2(x - 20, 13)
	if key == "balls":
		card.draw_circle(p - Vector2(4, 0), 3, tint)
		card.draw_circle(p - Vector2(5, 1), 1, Color.WHITE)
	elif key == "materials":
		for i in 3:
			card.draw_rect(Rect2(p.x - 3, p.y - 4 + i * 3, 7, 2), tint)
	elif key == "fire":
		card.draw_colored_polygon(PackedVector2Array([p + Vector2(1, -5), p + Vector2(3, 3), p + Vector2(-3, 3)]), tint)
	else:
		card.draw_rect(Rect2(p - Vector2(3, 4), Vector2(6, 8)), tint, false, 1.2)
		card.draw_rect(Rect2(p - Vector2(2, 0), Vector2(4, 3)), tint)


func _make_action_row(parent: VBoxContainer, key: String, label: String) -> Button:
	var row := VBoxContainer.new()
	row.add_theme_constant_override("separation", 1)
	row.name = "Action_%s" % key
	parent.add_child(row)
	var button := Button.new()
	button.name = "Button_%s" % key
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.text = label
	button.custom_minimum_size = Vector2(0, 26)
	button.pressed.connect(_on_action_pressed.bind(key))
	_console_button(button)
	row.add_child(button)
	var reason := Label.new()
	reason.name = "Reason_%s" % key
	reason.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	reason.add_theme_font_size_override("font_size", 13)
	reason.add_theme_color_override("font_color", NeutralThemeScript.TEXT_MUTED)
	reason.custom_minimum_size = Vector2(0, 15)
	row.add_child(reason)
	_action_buttons[key] = button
	_action_reasons[key] = reason
	return button


func _fit_command_panel() -> void:
	if _command_panel.is_visible_in_tree() and _command_panel.custom_minimum_size != Vector2.ZERO:
		_command_panel.reset_size()
		if _compact and _court_preview != null and _court_preview.visible:
			_command_panel.position.x = _view_size.x - _command_panel.size.x - 5


func _build_command_panel() -> void:
	_command_panel = PanelContainer.new()
	_command_panel.name = "CommandPanel"
	_command_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	NeutralThemeScript.apply_panel(_command_panel, true, 6, 10)
	var shell := _command_panel.get_theme_stylebox("panel") as StyleBoxFlat
	shell.bg_color = Color("#111d27")
	shell.border_width_top = 3
	shell.shadow_size = 12
	_root.add_child(_command_panel)
	# Wrapped hints can transiently measure at one character per line.
	# Reclaim the space once the scroll area has its real width.
	_command_panel.minimum_size_changed.connect(_fit_command_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	_command_panel.add_child(box)

	var header := HBoxContainer.new()
	box.add_child(header)
	_identity_label = Label.new()
	_identity_label.name = "IdentityLabel"
	_identity_label.text = "蓝方 · 我的阵营"
	_identity_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	NeutralThemeScript.apply_label(_identity_label, 16, NeutralThemeScript.TEXT)
	header.add_child(_identity_label)

	_incoming_btn = Button.new()
	_incoming_btn.name = "IncomingProposalButton"
	_incoming_btn.visible = false
	_incoming_btn.pressed.connect(_on_incoming_pressed)
	_console_button(_incoming_btn, 14, true)
	_incoming_btn.add_theme_color_override("font_color", NeutralThemeScript.WARN)
	box.add_child(_incoming_btn)

	var res_row := HBoxContainer.new()
	res_row.add_theme_constant_override("separation", 4)
	box.add_child(res_row)
	for item in [["fire", "火力"], ["reserve", "储备"], ["materials", "建材"], ["balls", "控制球"]]:
		var key: String = item[0]
		var card := PanelContainer.new()
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var tone: Color = RESOURCE_TONES[res_row.get_child_count()]
		var style := NeutralThemeScript.card_style()
		style.set_corner_radius_all(8)
		style.bg_color = Color("#1c2b36")
		card.add_theme_stylebox_override("panel", style)
		card.draw.connect(_resource_mark.bind(card, key, tone))
		res_row.add_child(card)
		var cv := VBoxContainer.new()
		cv.add_theme_constant_override("separation", 0)
		card.add_child(cv)
		var title := Label.new()
		title.text = item[1]
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		NeutralThemeScript.apply_label(title, 13, NeutralThemeScript.TEXT_MUTED)
		cv.add_child(title)
		var value := Label.new()
		value.text = "0"
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		NeutralThemeScript.apply_label(value, 18, tone)
		value.name = "Value_%s" % key
		cv.add_child(value)
		_resource_labels[key] = value

	var direction_title := Label.new()
	direction_title.text = "发展方向"
	NeutralThemeScript.apply_label(direction_title, 13, NeutralThemeScript.WARN)
	box.add_child(direction_title)
	var dir_row := HBoxContainer.new()
	dir_row.add_theme_constant_override("separation", 4)
	box.add_child(dir_row)
	for mode_value in range(3):
		var btn := Button.new()
		btn.name = "Direction_%d" % mode_value
		btn.text = DIRECTION_LABELS[mode_value]
		btn.toggle_mode = true
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(0, 28)
		btn.pressed.connect(_on_direction_pressed.bind(mode_value))
		_console_button(btn)
		_direction_tint(btn, mode_value)
		dir_row.add_child(btn)
		_direction_buttons.append(btn)
	_direction_hint = Label.new()
	_direction_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_direction_hint.add_theme_font_size_override("font_size", 13)
	_direction_hint.add_theme_color_override("font_color", NeutralThemeScript.TEXT_MUTED)
	box.add_child(_direction_hint)

	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 4)
	box.add_child(tabs)
	for i in range(TAB_IDS.size()):
		var tid: String = TAB_IDS[i]
		var tbtn := Button.new()
		tbtn.name = "Tab_%s" % tid
		tbtn.text = TAB_LABELS[i]
		tbtn.toggle_mode = true
		tbtn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tbtn.custom_minimum_size = Vector2(0, 25)
		tbtn.pressed.connect(_on_tab_pressed.bind(tid))
		_console_button(tbtn)
		tabs.add_child(tbtn)
		_tab_buttons[tid] = tbtn

	var scroll := ScrollContainer.new()
	scroll.name = "ActionScroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	var action_root := VBoxContainer.new()
	action_root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	action_root.add_theme_constant_override("separation", 4)
	scroll.add_child(action_root)

	var develop_box := VBoxContainer.new()
	develop_box.add_theme_constant_override("separation", 5)
	action_root.add_child(develop_box)
	_tab_boxes["develop"] = develop_box
	_make_action_row(develop_box, "buy_ball", "购买控制球")
	_make_action_row(develop_box, "build_aux", "建设副炮台")
	_make_action_row(develop_box, "upgrade_primary", "升级主炮台")
	_make_action_row(develop_box, "upgrade_aux", "升级副炮台")

	var military_box := VBoxContainer.new()
	military_box.add_theme_constant_override("separation", 5)
	action_root.add_child(military_box)
	_tab_boxes["military"] = military_box
	_make_action_row(military_box, "policy", "火力策略")
	_make_action_row(military_box, "flood", "火力泄洪")
	_make_action_row(military_box, "gravity", "局部引力")
	_make_action_row(military_box, "blast", "幸运爆炸")
	_fire_gear_label = Label.new()
	_fire_gear_label.add_theme_font_size_override("font_size", 13)
	_fire_gear_label.add_theme_color_override("font_color", NeutralThemeScript.TEXT_MUTED)
	military_box.add_child(_fire_gear_label)

	var diplo_box := VBoxContainer.new()
	diplo_box.add_theme_constant_override("separation", 5)
	action_root.add_child(diplo_box)
	_tab_boxes["diplomacy"] = diplo_box
	var target_row := HBoxContainer.new()
	target_row.add_theme_constant_override("separation", 6)
	diplo_box.add_child(target_row)
	var target_label := Label.new()
	target_label.text = "对象"
	NeutralThemeScript.apply_label(target_label, 12, NeutralThemeScript.TEXT_MUTED)
	target_row.add_child(target_label)
	_diplomacy_target = OptionButton.new()
	_diplomacy_target.name = "DiplomacyTarget"
	_diplomacy_target.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_diplomacy_target.add_theme_font_size_override("font_size", 12)
	var fc: int = int(_main.runtime.faction_count) if _main != null and _main.runtime != null else 4
	for f in range(fc):
		_diplomacy_target.add_item(_faction_name(f), f)
	_diplomacy_target.select(mini(1, maxi(0, fc - 1)))
	target_row.add_child(_diplomacy_target)
	if _main.runtime.map_id in [MapRules.HEXAGON_6, MapRules.THRONE, MapRules.ROYAL_COURT, MapRules.OCTAGON_8, MapRules.BRIDGEHEADS]:
		_diplomacy_target.select((_ff() + 1) % fc)
		_diplomacy_target.set_item_disabled(_ff(), true)
		_campaign_row = HBoxContainer.new()
		diplo_box.add_child(_campaign_row)
		_foe_choice = OptionButton.new()
		_foe_choice.add_item("仅停火")
		for f in fc:
			_foe_choice.add_item("合围 " + _faction_name(f))
		var opposite := (_ff() + fc / 2) % fc
		_foe_choice.select(opposite + 1)
		_price_choice = OptionButton.new()
		for title in ["少量让地", "标准让地", "加倍让地"]:
			_price_choice.add_item(title)
		_price_choice.select(1)
		for menu: OptionButton in [_foe_choice, _price_choice]:
			menu.add_theme_font_size_override("font_size", 12)
			menu.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_campaign_row.add_child(menu)
			menu.item_selected.connect(_on_terms_changed)
		_diplomacy_target.item_selected.connect(_on_terms_changed)
		target_row.hide()
		_campaign_row.hide()
		_pact_controls = VBoxContainer.new()
		diplo_box.add_child(_pact_controls)
		_build_pact_choices("盟友", _diplomacy_target)
		_build_pact_choices("合围", _foe_choice)
		_build_pact_choices("让地", _price_choice)
	_diplomacy_propose_btn = Button.new()
	_diplomacy_propose_btn.name = "DiplomacyProposeButton"
	_diplomacy_propose_btn.text = "提议结盟"
	_diplomacy_propose_btn.button_down.connect(func(): _pressed_quote = _offer_cells.duplicate())
	_diplomacy_propose_btn.pressed.connect(_on_diplomacy_propose)
	_console_button(_diplomacy_propose_btn)
	diplo_box.add_child(_diplomacy_propose_btn)
	_diplomacy_terms_label = Label.new()
	_diplomacy_terms_label.name = "DiplomacyTermsLabel"
	_diplomacy_terms_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_diplomacy_terms_label.add_theme_font_size_override("font_size", 13)
	_diplomacy_terms_label.add_theme_color_override("font_color", NeutralThemeScript.WARN)
	diplo_box.add_child(_diplomacy_terms_label)
	var response_row := HBoxContainer.new()
	response_row.add_theme_constant_override("separation", 4)
	diplo_box.add_child(response_row)
	_diplomacy_accept_btn = Button.new()
	_diplomacy_accept_btn.name = "DiplomacyAcceptButton"
	_diplomacy_accept_btn.text = "接受"
	_diplomacy_accept_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_diplomacy_accept_btn.pressed.connect(_on_diplomacy_respond.bind(true))
	_console_button(_diplomacy_accept_btn)
	response_row.add_child(_diplomacy_accept_btn)
	if _campaign_row != null:
		_counter_btn = Button.new()
		_counter_btn.pressed.connect(_on_diplomacy_respond.bind(true, true))
		_counter_btn.tooltip_text = "要求多给一半土地，谈崩将失去原报价"
		_console_button(_counter_btn)
		response_row.add_child(_counter_btn)
	_diplomacy_reject_btn = Button.new()
	_diplomacy_reject_btn.name = "DiplomacyRejectButton"
	_diplomacy_reject_btn.text = "拒绝"
	_diplomacy_reject_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_diplomacy_reject_btn.pressed.connect(_on_diplomacy_respond.bind(false))
	_console_button(_diplomacy_reject_btn)
	response_row.add_child(_diplomacy_reject_btn)
	if _campaign_row != null:
		_relief_btn = Button.new()
		_console_button(_relief_btn, 14, true)
		_relief_btn.pressed.connect(_on_relief)
		var relief_row := HBoxContainer.new()
		diplo_box.add_child(relief_row)
		_relief_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		relief_row.add_child(_relief_btn)
		_cycle_relief = Button.new()
		_cycle_relief.text = "换一家"
		_console_button(_cycle_relief)
		_cycle_relief.pressed.connect(_next_relief)
		relief_row.add_child(_cycle_relief)
		_aid_row = HBoxContainer.new()
		# The first tab switch can measure this row before the ally list is ready.
		_aid_row.hide()
		diplo_box.add_child(_aid_row)
		for side in fc:
			var aid_btn := Button.new()
			aid_btn.text = "援助 %s · 8 储备" % _faction_name(side)
			aid_btn.tooltip_text = "花费 8 储备为该盟友补充 8 火力，每份盟约限一次"
			aid_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_console_button(aid_btn)
			aid_btn.pressed.connect(_on_aid.bind(side))
			_aid_buttons.append(aid_btn)
			_aid_row.add_child(aid_btn)
	_diplomacy_betray_btn = Button.new()
	_diplomacy_betray_btn.name = "DiplomacyBetrayButton"
	_diplomacy_betray_btn.text = "背叛盟友"
	_diplomacy_betray_btn.pressed.connect(_on_diplomacy_betray)
	_console_button(_diplomacy_betray_btn)
	diplo_box.add_child(_diplomacy_betray_btn)
	_diplomacy_summary_label = Label.new()
	_diplomacy_summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_diplomacy_summary_label.add_theme_font_size_override("font_size", 13)
	_diplomacy_summary_label.add_theme_color_override("font_color", NeutralThemeScript.TEXT_MUTED)
	diplo_box.add_child(_diplomacy_summary_label)
	_battery_view = Control.new()
	_battery_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_battery_view.custom_minimum_size = Vector2(0, 108)
	_battery_view.draw.connect(_draw_battery)
	action_root.add_child(_battery_view)
	_select_tab("develop")


# Read-only cutaway of the player's battery. Its gauges share the exact
# inventory, reserve floor, and remaining allocation used by the fire system.
func _update_battery(f: int) -> void:
	var rt = _main.runtime
	var fs = rt.fire_system
	if fs == null or rt.turret_roster == null:
		_battery_view.hide()
		return
	var ids: Array = rt.turret_roster.live_ids(f)
	var hp := 0
	var capacity := 0
	for id in ids:
		var gun = rt.turret_roster.entity(id)
		hp += gun.health
		capacity += gun.max_health
	var state := [f, ids.size(), hp, capacity, fs.inventory[f], fs.get_reserve_target(f),
		fs.flood_active[f], fs.flood_shots_left[f], fs.get_aggregation_weight()]
	if state != _battery_state:
		_battery_state = state
		_battery_view.queue_redraw()


func set_court_preview(enabled: bool) -> void:
	if enabled and _court_preview == null:
		_court_preview = Node2D.new()
		_court_preview.position = Vector2(37, 50)
		_court_preview.draw.connect(_draw_court_gun)
		_battery_view.add_child(_court_preview)
	if _court_preview != null:
		_court_preview.visible = enabled
	_battery_view.queue_redraw()
	for label in _resource_labels.values():
		label.get_parent().get_parent().queue_redraw()
	_update_direction_hint()
	if _expanded:
		refit(_view_size)


func _draw_court_gun() -> void:
	var gun = _main.runtime.turrets.get(_ff())
	if is_instance_valid(gun):
		var snapshot: Dictionary = gun.presentation_snapshot()
		snapshot.presentation_bound = true
		preload("res://scripts/render/TurretRenderer.gd").draw(_court_preview, snapshot)


func _draw_battery() -> void:
	if _battery_state.is_empty():
		return
	var c := _battery_view
	var w := c.size.x
	var s := _battery_state
	var tint := GameConfig.faction_color(s[0]).lightened(0.25)
	var study := _court_preview != null and _court_preview.visible
	var font := c.get_theme_default_font() if study else ThemeDB.fallback_font
	var brass := Color("#a2c9db") if study else Color("#d4b982")
	c.draw_rect(Rect2(0, 6, w, 100), Color("#0c161e"))
	c.draw_line(Vector2(0, 6), Vector2(w, 6), Color("#40515a"))
	# Engraved elevation of the gun, on an eight-unit drafting grid.
	for i in 10:
		c.draw_line(Vector2(6 + 8 * i, 14), Vector2(6 + 8 * i, 88), Color("#1b2b36"))
		c.draw_line(Vector2(6, 14 + 8 * i), Vector2(78, 14 + 8 * i), Color("#1b2b36"))
	var p := Vector2(37, 50)
	c.draw_arc(p, 26, 0, TAU, 36, Color("#567081"), 1.0, true)
	for i in 12:
		var v := Vector2.from_angle(i * PI / 6)
		c.draw_line(p + v * 23, p + v * 28, brass if i % 3 == 0 else Color("#415666"))
	if not study:
		c.draw_circle(p, 19, Color("#263d4b"))
		c.draw_arc(p, 18, 0, TAU, 32, tint, 2.3, true)
		# Follow the same live gun as the board marker, including view rotation.
		if _battery_heading != Vector2.ZERO:
			c.draw_line(p, p + _battery_heading * 32, tint, 10, true)
			c.draw_line(p, p + _battery_heading * 30, Color("#182733"), 7, true)
		c.draw_circle(p, 9, Color("#0d171f"))
		c.draw_circle(p, 6, brass if s[6] else tint)
	c.draw_string(font, Vector2(24, 99), "×%d" % s[8], HORIZONTAL_ALIGNMENT_CENTER, 28, 11, brass)
	var span := w - 102
	c.draw_string(font, Vector2(91, 25), "在役炮台  %d" % s[1], HORIZONTAL_ALIGNMENT_LEFT, span, 12, tint)
	var txt := "耐久  %d / %d" % [s[2], s[3]]
	c.draw_string(font, Vector2(91, 46), txt, HORIZONTAL_ALIGNMENT_LEFT, span, 12, NeutralThemeScript.TEXT)
	var status := "库存 %d   留存目标 %d" % [s[4], s[5]] if s[5] > 0 else "持续射击   库存 %d" % s[4]
	if s[6]:
		status = "泄洪中   待发 %d" % s[7]
	c.draw_string(font, Vector2(91, 79), status, HORIZONTAL_ALIGNMENT_LEFT, span, 12, brass)
	for row in 2:
		var value := float(s[2]) / maxi(1, s[3]) if row == 0 else float(s[4]) / maxi(1, s[5] if s[5] else _main.runtime.fire_system.inventory_cap())
		var y := 53 + 33 * row
		c.draw_rect(Rect2(91, y, span, 5), Color("#31414c"))
		c.draw_rect(Rect2(91, y, span * clampf(value, 0, 1), 5), tint if row == 0 else brass)
		for i in range(1, 12):
			c.draw_line(Vector2(91 + i * span / 12, y), Vector2(91 + i * span / 12, y + 5), Color("#0c161e"))


func _build_quick_bar() -> void:
	_quick_bar = PanelContainer.new()
	_quick_bar.name = "QuickCommandBar"
	_quick_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	_quick_bar.visible = false
	var style: StyleBoxFlat = NeutralThemeScript.panel_style(true, 8, 2)
	style.content_margin_left = 8.0
	style.content_margin_right = 8.0
	style.content_margin_top = 1.0
	style.content_margin_bottom = 1.0
	_quick_bar.add_theme_stylebox_override("panel", style)
	_root.add_child(_quick_bar)
	var row1 := HBoxContainer.new()
	row1.add_theme_constant_override("separation", 8)
	_quick_bar.add_child(row1)
	_court_dock = preload("res://scripts/ui/CourtDock.gd").new()
	_court_dock.wrap(row1, _court_dock)
	_quick_identity = Label.new()
	_quick_identity.text = "我方"
	NeutralThemeScript.apply_label(_quick_identity, 16, NeutralThemeScript.TEXT)
	row1.add_child(_quick_identity)
	_quick_resources = Label.new()
	_quick_resources.text = "火力 0  储备 0  建材 0  球 1/8"
	NeutralThemeScript.apply_label(_quick_resources, 15, NeutralThemeScript.TEXT)
	row1.add_child(_quick_resources)
	var spacer := Control.new()
	_court_dock.wrap(row1, spacer).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_field_hint = Label.new()
	_field_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_field_hint.clip_text = true
	_field_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	NeutralThemeScript.apply_label(_field_hint, 13, NeutralThemeScript.WARN)
	spacer.add_child(_field_hint)
	_field_hint.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	_field_hint.offset_bottom = 18
	spacer.resized.connect(func(): _field_hint.visible = not _court_dock.visible and spacer.size.x >= 235)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	_court_dock.wrap(row1, actions)
	for mode_value in range(3):
		var btn := Button.new()
		btn.text = DIRECTION_LABELS[mode_value]
		btn.toggle_mode = true
		btn.custom_minimum_size = Vector2(60, 32)
		btn.pressed.connect(_on_direction_pressed.bind(mode_value))
		_console_button(btn, 15)
		_tighten_quick_button(btn)
		_direction_tint(btn, mode_value)
		actions.add_child(btn)
		_quick_direction_buttons.append(btn)
	_quick_incoming_btn = Button.new()
	_quick_incoming_btn.visible = false
	_quick_incoming_btn.custom_minimum_size = Vector2(0, 32)
	_quick_incoming_btn.pressed.connect(_on_incoming_pressed)
	_console_button(_quick_incoming_btn, 15, true)
	_tighten_quick_button(_quick_incoming_btn)
	_quick_incoming_btn.add_theme_color_override("font_color", NeutralThemeScript.WARN)
	actions.add_child(_quick_incoming_btn)
	# Incoming proposals use the flexible space, never shift the three mode buttons.
	actions.move_child(_quick_incoming_btn, _quick_direction_buttons[0].get_index())
	_quick_expand_btn = Button.new()
	_quick_expand_btn.name = "QuickExpandButton"
	_quick_expand_btn.text = "详情 ▲"
	_quick_expand_btn.custom_minimum_size = Vector2(78, 32)
	_quick_expand_btn.pressed.connect(_on_expand_pressed)
	_console_button(_quick_expand_btn, 15, true)
	_tighten_quick_button(_quick_expand_btn)
	actions.add_child(_quick_expand_btn)
	_quick_event_label = Label.new()
	_quick_event_label.name = "QuickEventLabel"
	_quick_event_label.clip_text = true
	_quick_event_label.text = "战争事件：等待开局"
	NeutralThemeScript.apply_label(_quick_event_label, 13, NeutralThemeScript.TEXT)
	_quick_event_label.custom_minimum_size = Vector2(0, 14)
	_quick_event_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_quick_event_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	spacer.add_child(_quick_event_label)
	_quick_event_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_quick_event_label.offset_top = -19


func _tighten_quick_button(btn: Button) -> void:
	for state_name in ["normal", "hover", "pressed", "focus", "disabled"]:
		var sb = btn.get_theme_stylebox(state_name)
		if sb is StyleBoxFlat:
			var tight: StyleBoxFlat = (sb as StyleBoxFlat).duplicate() as StyleBoxFlat
			tight.content_margin_left = 6.0
			tight.content_margin_right = 6.0
			tight.content_margin_top = 0.0
			tight.content_margin_bottom = 0.0
			btn.add_theme_stylebox_override(state_name, tight)


func _build_faction_popup() -> void:
	_faction_popup = PanelContainer.new()
	_faction_popup.name = "FactionDetailPopup"
	_faction_popup.z_index = 2
	_faction_popup.visible = false
	_faction_popup.mouse_filter = Control.MOUSE_FILTER_STOP
	_faction_popup.custom_minimum_size = Vector2(272.0, 0.0)
	NeutralThemeScript.apply_panel(_faction_popup, true, 10, 10)
	_root.add_child(_faction_popup)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	_faction_popup.add_child(box)
	_popup_title = Label.new()
	NeutralThemeScript.apply_label(_popup_title, 15, NeutralThemeScript.TEXT)
	box.add_child(_popup_title)
	_popup_body = Label.new()
	_popup_body.autowrap_mode = TextServer.AUTOWRAP_OFF
	NeutralThemeScript.apply_label(_popup_body, 14, NeutralThemeScript.TEXT_MUTED)
	box.add_child(_popup_body)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	box.add_child(row)
	_popup_observe_btn = Button.new()
	_popup_observe_btn.name = "ObserveFactionButton"
	_popup_observe_btn.text = "设为观察"
	_popup_observe_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_popup_observe_btn.pressed.connect(_on_popup_observe)
	_console_button(_popup_observe_btn)
	row.add_child(_popup_observe_btn)
	_popup_close_btn = Button.new()
	_popup_close_btn.text = "关闭"
	_popup_close_btn.pressed.connect(_on_popup_close)
	_console_button(_popup_close_btn)
	row.add_child(_popup_close_btn)


func _select_tab(tab: String) -> void:
	if not TAB_IDS.has(tab):
		tab = "develop"
	_active_tab = tab
	if _battery_view != null:
		_battery_view.visible = tab != "diplomacy" or _campaign_row == null
	for tid in _tab_buttons.keys():
		var btn: Button = _tab_buttons[tid]
		if btn != null and is_instance_valid(btn):
			btn.button_pressed = (tid == tab)
	for tid in _tab_boxes.keys():
		var box: Control = _tab_boxes[tid]
		if box != null and is_instance_valid(box):
			box.visible = (tid == tab)


func _on_tab_pressed(tab: String) -> void:
	field_orders.close()
	_select_tab(tab)
	_refresh()


func _sync_expand_caption() -> void:
	if _court_dock.visible:
		_quick_expand_btn.text = "收起" if _expanded else "详情"
	else:
		_quick_expand_btn.text = "收起 ▼" if _expanded else "详情 ▲"


func _on_expand_pressed() -> void:
	field_orders.close()
	_expanded = not _expanded
	_sync_expand_caption()
	# Keep development tab as the landing view when opening the compact sheet.
	refit(_view_size)


func _on_incoming_pressed() -> void:
	field_orders.close()
	_select_tab("diplomacy")
	if _compact and not _expanded:
		_expanded = true
		if _quick_expand_btn != null:
			_sync_expand_caption()
	refit(_view_size)


func _on_direction_pressed(mode_value: int) -> void:
	var f: int = _ff()
	if f < 0 or _main == null:
		return
	if _main.runtime.development != null and int(_main.runtime.development.mode(f)) == mode_value:
		_refresh()
		return
	_main.set_development_mode(f, mode_value, int(FactionAIState.Controller.HUMAN))
	_refresh()


func _on_action_pressed(key: String) -> void:
	field_orders.close()
	var f: int = _ff()
	if f < 0 or _main == null or not is_instance_valid(_main):
		return
	var actor: int = int(FactionAIState.Controller.HUMAN)
	match key:
		"buy_ball":
			_main._buy_add_ball(f, actor)
		"build_aux":
			_main._begin_construction_placement(f, actor)
		"upgrade_primary":
			var roster = _main.runtime.turret_roster
			var primary = _main.runtime.turrets.get(f)
			if roster != null and primary != null and is_instance_valid(primary):
				_main.upgrade_turret(int(roster.id_of(primary)), f, actor)
		"upgrade_aux":
			var aux_id: int = int(_main.runtime.development.auxiliary_id(f)) if _main.runtime.development != null else 0
			if aux_id > 0:
				_main.upgrade_turret(aux_id, f, actor)
		"policy":
			_main.set_fire_policy(f, actor, not _main.is_faction_stockpiling(f))
		"flood":
			var result = _main._request_fire_flood(f, actor)
			if result is Dictionary and bool(result.get("ok", false)):
				var amount: int = int(result.get("amount", 0))
				if amount > 0 and amount <= GameConfig.FIRE_FLOOD_LOW_HINT_AMOUNT:
					_main._show_center_banner("火力泄洪", "%s 释放 %d 发 · 库存较低，仍进入 %d 秒冷却" % [
						_faction_name(f), amount, int(GameConfig.FIRE_FLOOD_COOLDOWN)
					], GameConfig.faction_color(f), true)
		"gravity":
			_main._begin_local_gravity_targeting(f, actor)
		"blast":
			_main._buy_lucky_blast(f, actor)
	_refresh()


func _diplomacy_actor() -> int:
	var f: int = _ff()
	if f < 0 or _is_eliminated(f):
		return -1
	return f


func _diplomacy_reason(reason: String, target_id: int, proposer: int) -> String:
	var target_label: String = _faction_name(target_id)
	match reason:
		"objective":
			return "请选择仍在场的第三方"
		"two_left":
			return "仅剩两方，终局禁止结盟"
		"has_ally":
			if _main != null and _main.runtime != null and _main.runtime.diplomacy != null and proposer >= 0 and int(_main.runtime.diplomacy.ally_of(proposer)) >= 0:
				return "你已有盟友（每方最多1名盟友）"
			return "%s 已有盟友（每方最多1名盟友）" % target_label
		"blocked":
			return "与 %s 处于背叛/解盟封锁期" % target_label
		"pending":
			return "已有待回应的结盟提案"
		"no_border":
			return "与 %s 无接壤边界" % target_label
		"no_compensation":
			return "没有可用于补偿的边界格"
		"self":
			return "不能向自己提议"
		"dead":
			return "目标已淘汰或不可用"
		"inactive":
			return "对局未启用手动外交"
		"":
			return ""
	return "当前不可提议（%s）" % reason


func _build_pact_choices(title: String, menu: OptionButton) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 3)
	_pact_controls.add_child(row)
	var label := Label.new()
	label.text = title
	NeutralThemeScript.apply_label(label, 13, NeutralThemeScript.TEXT_MUTED)
	row.add_child(label)
	var items := {}
	for idx in menu.item_count:
		var side := idx - 1 if menu == _foe_choice else idx
		var bid := menu == _price_choice
		if not bid and side == _ff():
			continue
		var chip := Button.new()
		chip.custom_minimum_size.y = 27
		chip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		chip.toggle_mode = true
		var col := NeutralThemeScript.WARN if bid or side < 0 else GameConfig.faction_color(side)
		chip.text = ["少量", "标准", "高价"][idx] if bid else ("停火" if side < 0 else _faction_name(side).left(1))
		_console_button(chip)
		for state in ["normal", "hover", "pressed", "disabled"]:
			var frame := chip.get_theme_stylebox(state) as StyleBoxFlat
			frame.content_margin_left = 2
			frame.content_margin_right = 2
			frame.border_width_bottom = 3
			if state == "pressed":
				frame.bg_color = col.lightened(0.38)
				frame.border_color = Color("#ffe1a0")
			elif state != "disabled":
				frame.border_color = col
				frame.bg_color = col.darkened(0.66 if state == "normal" else 0.36)
		chip.add_theme_color_override("font_hover_pressed_color", Color("#14222d"))
		chip.pressed.connect(_choose_pact.bind(menu, idx))
		row.add_child(chip)
		items[idx] = chip
	_pact_buttons[menu] = items


func _choose_pact(menu: OptionButton, idx: int) -> void:
	menu.select(idx)
	_on_terms_changed(idx)


func _sync_pact_choices(f: int, target: int, d: DiplomacyState, terms: Dictionary) -> void:
	var field = _main.runtime.battlefield
	var contacts := {}
	# Use the live border index, including contacts through a bridgehead.
	for normal in [Vector2i.DOWN, Vector2i.RIGHT]:
		var edges: Dictionary = field._frontier_h if normal == Vector2i.DOWN else field._frontier_v
		for cell in edges:
			var a: int = field.owner_at(cell)
			var b: int = field.owner_at(cell - normal)
			if a == f:
				contacts[b] = true
			if b == f:
				contacts[a] = true
	var own := int(field.owner_counts.get(f, 0))
	var other := int(field.owner_counts.get(target, 0))
	var base := DiplomacyState.compensation_cell_count(own, other, terms.eligible.size())
	for menu in _pact_buttons:
		for i in _pact_buttons[menu]:
			var btn: Button = _pact_buttons[menu][i]
			var why := ""
			if menu == _price_choice:
				var amount := Campaign.price(base, i, mini(terms.eligible.size(), own - 1))
				btn.text = ["少量", "标准", "高价"][i] + (" %d" % amount if amount > 0 else "")
				btn.disabled = not terms.ok
			elif menu == _diplomacy_target:
				if not _main._diplomacy_faction_alive(i):
					why = "已淘汰"
				elif d.has_ally(i):
					why = "已有盟友"
				elif not contacts.has(i):
					why = "未接壤"
				elif d.has_pending_for(i) or d.proposal_blocked(f, i, _main.match_tick):
					why = "暂不可谈判"
				btn.disabled = not why.is_empty()
			else:
				btn.disabled = _foe_choice.is_item_disabled(i)
			btn.tooltip_text = menu.get_item_text(i) + (" · " + why if not why.is_empty() else "")
			btn.set_pressed_no_signal(i == menu.selected and not btn.disabled)


func _objective() -> int:
	return _foe_choice.selected - 1 if _foe_choice != null else -1


func _bid() -> int:
	return _price_choice.selected if _price_choice != null else 1


func _on_terms_changed(_index: int) -> void:
	field_orders.close()
	_reply = ""
	if _objective() == _diplomacy_target.selected:
		_foe_choice.select(0)
	_refresh()


func _next_relief() -> void:
	if _relief_options.size() > 1:
		var i := _relief_options.find(_relief_pick)
		_relief_pick = _relief_options[(i + 1) % _relief_options.size()]
		_refresh()


func _on_relief() -> void:
	if _relief_pick.is_empty():
		return
	var pick := _relief_pick
	Campaign.join(_main, _ff(), pick.sponsor, pick.helper, pick.foe, int(FactionAIState.Controller.HUMAN))
	_refresh()


func _on_aid(side: int) -> void:
	Campaign.send_aid(_main, _ff(), side, int(FactionAIState.Controller.HUMAN))
	_refresh()


func _refresh_relief(f: int, d: DiplomacyState, lines: PackedStringArray) -> void:
	var rt = _main.runtime
	var cold: bool = _main.is_game_over or _main.is_simulation_frozen()
	if not _relief_btn.button_pressed:
		_relief_options = Campaign.relief_options(_main, f)
		var next: Dictionary = {} if _relief_options.is_empty() else _relief_options[0]
		for offer in _relief_options:
			if offer.helper == _relief_pick.get("helper", -1) and offer.sponsor == _relief_pick.get("sponsor", -1) and offer.foe == _relief_pick.get("foe", -1):
				next = offer
		_relief_pick = next
	_cycle_relief.visible = _relief_options.size() > 1
	_relief_btn.get_parent().visible = not _relief_pick.is_empty()
	_relief_btn.visible = not _relief_pick.is_empty()
	if _relief_btn.visible:
		var pick := _relief_pick
		_relief_btn.disabled = cold
		if pick.helper == f:
			_relief_btn.text = "加入 %s、%s · 合围 %s" % [_faction_name(pick.sponsor), _faction_name(d.ally_of(pick.sponsor)), _faction_name(pick.foe)]
			lines.append("加入后须战至盟约结束 · 还剩 %d 秒" % ceili(d.remaining(pick.sponsor, _main.match_tick) / 60.0))
		else:
			_relief_btn.text = "邀请 %s 加入联军" % _faction_name(pick.helper)
	if _relief_btn.visible or d.support[f] >= 0 or d.helper(f) >= 0:
		lines.append("目标出局，两家各付援军至多 2 格接壤土地")
	_aid_row.visible = d.has_ally(f) and not d.supplied[f]
	if _aid_row.visible:
		var aid_cost := Campaign.aid_cost(rt, f)
		for id in d.faction_count:
			var button := _aid_buttons[id]
			button.visible = d.are_allies(f, id)
			button.text = "援助 %s · %d 储备" % [_faction_name(id), aid_cost]
			button.tooltip_text = "花费 %d 储备为该盟友补充 8 火力，每份盟约限一次" % aid_cost
			button.disabled = cold or rt.development.reserve.balance(f) < aid_cost or rt.fire_system.inventory[id] + Campaign.AID > rt.fire_system.inventory_cap()
		lines.append("%d 储备换盟友 8 火力 · 本次限一次" % aid_cost)
	elif d.supplied[f]:
		lines.append("已送出 8 火力")


func _refresh_campaign(f: int, target: int, summary: Dictionary, terms: Dictionary) -> void:
	var d: DiplomacyState = _main.runtime.diplomacy
	var tick: int = _main.match_tick
	var incoming := int(summary.pending_in)
	var ally := int(summary.ally)
	_offer_cells = terms.cells
	if incoming >= 0:
		_offer_cells = d.get_pending(incoming, f).cells
	var free: bool = ally < 0 and incoming < 0 and summary.pending_out < 0
	_pact_controls.visible = free
	_diplomacy_propose_btn.visible = free
	_diplomacy_accept_btn.get_parent().visible = incoming >= 0
	_diplomacy_betray_btn.visible = ally >= 0 and d.support[f] < 0
	if not free:
		_reply = ""
	if _active_tab != "diplomacy":
		return
	for id in d.faction_count:
		_foe_choice.set_item_disabled(id + 1, id in [f, target] or not _main._diplomacy_faction_alive(id))
	if free:
		_sync_pact_choices(f, target, d, terms)
	if incoming < 0:
		_counter_btn.hide()
	var lines := PackedStringArray()
	if ally >= 0:
		var goal := d.goal(f)
		var status := "与 %s 停火中" % _faction_name(ally)
		if goal >= 0:
			var phase := (tick - d.alliance_started_tick[d.host(f)]) % DiplomacyState.SALVO_PERIOD
			var firing := phase < DiplomacyState.SALVO_TICKS
			var until := (DiplomacyState.SALVO_TICKS if firing else DiplomacyState.SALVO_PERIOD) - phase
			var peers := PackedStringArray()
			for member in d.group(f):
				if member != f:
					peers.append(_faction_name(member))
			status = "与 %s 合围 %s · 还剩 %d 秒\n%s %.1f 秒" % [
				"、".join(peers), _faction_name(goal), ceili(d.remaining(f, tick) / 60.0),
				"集中火力中 · 剩余" if firing else "距下次集火", until / 60.0]
		_diplomacy_terms_label.text = status
		lines.append("你是援军，盟约结束后自动退出" if d.support[f] >= 0 else "点盟友炮塔协商盟约 · 背盟会失信")
		_diplomacy_betray_btn.text = "保护期 · %d 秒" % ceili(summary.protection_remaining / 60.0) if summary.protection_remaining > 0 else "背叛盟友"
	elif incoming >= 0:
		var offer: Dictionary = _main.get_diplomacy_pending_terms(incoming, f)
		_counter_btn.visible = offer.objective >= 0 and _main.runtime.ai_state.is_ai(incoming)
		if offer.objective >= 0:
			_diplomacy_terms_label.text = "%s 愿给你 %d 格，合围 %s 60 秒\n请在 %.1f 秒内答复" % [
				_faction_name(incoming), offer.cells, _faction_name(offer.objective), offer.remaining_ticks / 60.0]
			lines.append("只结一盟，援军可参战。每 6 秒自动集火 2 秒，前 15 秒锁盟。")
			if _counter_btn.visible:
				_counter_btn.disabled = _diplomacy_accept_btn.disabled
				_counter_btn.text = "要 %d 格" % ceili(offer.cells * 1.5)
				lines.append("要求加价若遭拒，原报价失效")
	elif free and terms.ok:
		var foe := _objective()
		var verdict: Dictionary = _main._diplomacy_ai_evaluation(f, target, terms["count"], foe)
		var hint := "有意停火" if verdict.accept else "不愿停火，可尝试加价"
		if foe >= 0:
			hint = verdict.reason
			lines.append("合围 60 秒 · 双方前 15 秒不能背盟")
			lines.append("首轮开路，之后蓄火穿境不占地")
		else:
			lines.append("停火无固定期限 · 对方 15 秒内不能背盟")
		_diplomacy_terms_label.text = "%s · %s" % [_faction_name(target), hint]
		_diplomacy_propose_btn.text = "与%s%s · 让出 %d 格" % [_faction_name(target), "合围" + _faction_name(foe) if foe >= 0 else "停火", terms["count"]]
	if free:
		var attacked := PackedStringArray()
		for rival in d.faction_count:
			if d.goal(rival) == f:
				attacked.append(_faction_name(rival))
		if not attacked.is_empty():
			lines.append("正被 " + "、".join(attacked) + " 围攻")
	if free and target >= 0:
		var trust := int(d.goodwill[target][f])
		if trust != 0:
			lines.append("%s 记得你%s" % [_faction_name(target), "曾经援助它" if trust > 0 else "曾经背盟"])
	_refresh_relief(f, d, lines)
	if free and not _reply.is_empty():
		_diplomacy_terms_label.text = _reply
	var counts: Dictionary = _main.runtime.battlefield.owner_counts
	var ranking := counts.keys()
	ranking.sort_custom(func(a, b): return counts[a] > counts[b])
	var lead := PackedStringArray()
	for id in ranking:
		if id >= 0 and id < d.faction_count and _main._diplomacy_faction_alive(id):
			lead.append("%s %d" % [_faction_name(id), counts[id]])
			if lead.size() == 3:
				break
	if not _offer_cells.is_empty():
		lines.append("金色斜纹 · " + ("对方让出的土地" if incoming >= 0 else "我方将让出的土地"))
	lines.append("领土前三  " + "   ".join(lead))
	for a in d.faction_count:
		var b := d.ally[a]
		if b <= a or f in [a, b] or d.support[f] == a or d.support[f] == b:
			continue
		var pair := "%s + %s" % [_faction_name(a), _faction_name(b)]
		if d.helper(a) >= 0:
			pair += " + " + _faction_name(d.helper(a))
		var foe := d.objective[a]
		if foe < 0:
			lines.append(pair + " · 停火")
		else:
			lines.append("%s → %s · %d 秒" % [pair, "我方" if foe == f else _faction_name(foe), ceili(d.remaining(a, tick) / 60.0)])
	_diplomacy_summary_label.text = "\n".join(lines)


func visible_offer_cells() -> Array:
	if field_orders.mode != field_orders.Mode.CLOSED:
		return field_orders.cells
	if _campaign_row != null and _active_tab == "diplomacy" and _command_panel.is_visible_in_tree() and _command_live():
		return _offer_cells
	return []


func _on_diplomacy_propose() -> void:
	if field_orders.mode != field_orders.Mode.CLOSED:
		field_orders.close()
		_pressed_quote = []
		_reply = "请核对面板报价"
		_refresh()
		return
	var actor: int = _diplomacy_actor()
	if actor < 0 or _diplomacy_target == null or _main == null:
		return
	if _campaign_row != null:
		var fresh: Dictionary = _main.get_diplomacy_proposal_terms(actor, _diplomacy_target.get_selected_id(), _bid(), _objective())
		var changed: bool = not _pressed_quote.is_empty() and _pressed_quote != fresh.cells
		_pressed_quote = []
		if changed or fresh.cells != _offer_cells:
			_reply = "边境有变，请确认新报价"
			_refresh()
			return
	var result: Dictionary = _main.propose_alliance(actor, _diplomacy_target.get_selected_id(), int(FactionAIState.Controller.HUMAN), _bid(), _objective())
	_reply = ""
	if result.get("accepted", false) and _campaign_row != null:
		_main._confirm_player_action(actor, int(FactionAIState.Controller.HUMAN), "合围" if _objective() >= 0 else "停火")
	if result.has("evaluation") and not result.accepted:
		_reply = "遭到拒绝 · " + (str(result.evaluation.reason) if _objective() >= 0 else "对方不愿停火")
	_refresh()


func _on_diplomacy_respond(accept: bool, counter: bool = false) -> void:
	var actor: int = _diplomacy_actor()
	if actor < 0 or _main == null:
		return
	var summary: Dictionary = _main.get_diplomacy_summary(actor)
	var proposer: int = int(summary.get("pending_in", -1))
	if proposer >= 0:
		var outcome: Dictionary = _main.respond_alliance(proposer, actor, accept, int(FactionAIState.Controller.HUMAN), counter)
		if outcome.get("accepted", false) and _campaign_row != null:
			_main._confirm_player_action(actor, int(FactionAIState.Controller.HUMAN), "缔约")
		if accept and not outcome.get("accepted", false):
			_reply = proposal_failure(outcome.reason)
	else:
		_reply = "提案已结束"
	_refresh()


static func proposal_failure(reason: String) -> String:
	match reason:
		"counter_refused": return "对方拒绝加价，谈判结束"
		"expired": return "提案已过期"
		"no_proposal": return "提案已结束"
		"terms_changed": return "补偿地块已变化，需重新议价"
		"has_ally": return "一方已有盟友，不能重复结盟"
		"dead": return "参战方已出局，提案失效"
		"two_left": return "仅余两方，无法结盟"
		_: return "当前无法签约"


func _on_diplomacy_betray() -> void:
	var actor: int = _diplomacy_actor()
	if actor < 0 or _main == null:
		return
	_main.betray_alliance(actor, int(FactionAIState.Controller.HUMAN))
	_refresh()


func _on_event_log_pressed() -> void:
	if _main != null and _main.has_method("_toggle_war_event_overlay"):
		_main._toggle_war_event_overlay()
		_refresh()


func _on_war_review_pressed() -> void:
	field_orders.close()
	if _main != null and _main.has_method("open_war_review"):
		_main.open_war_review()


func _on_debug_pressed() -> void:
	if _main != null and _main.has_method("_toggle_debug_info_ui"):
		_main._toggle_debug_info_ui()
	_refresh()


func select_faction(faction_id: int) -> void:
	if _main == null or _main.runtime == null:
		return
	if faction_id < 0 or faction_id >= int(_main.runtime.faction_count):
		return
	field_orders.close()
	_info_faction = faction_id
	_faction_popup.visible = true
	_refresh_popup()


func close_faction_popup() -> void:
	_info_faction = -1
	if is_instance_valid(_faction_popup) and _faction_popup.visible:
		_faction_popup.visible = false
		if is_instance_valid(_command_panel) and is_instance_valid(_main):
			_command_panel.visible = _command_live() and (not _compact or _expanded)


func _on_popup_close() -> void:
	close_faction_popup()


func _on_popup_observe() -> void:
	if _main == null or _info_faction < 0:
		return
	_main.set_observed_faction(_info_faction)
	_refresh()


func _refit_popup(docked: bool) -> void:
	var w := 300.0
	var pos := Vector2((_view_size.x - w) * 0.5, 92)
	var console := _side_panel_rect(_view_size) if docked else Rect2()
	if console.has_area():
		w = console.size.x
		pos = console.position
	elif docked:
		# The roster yields its column to the selected score card.
		var left: float = _main._court_notice_rect().position.x + 14
		w = minf(248, floorf(_view_size.x - left - 10))
		pos = Vector2(_view_size.x - w - 10, 94)
		var diplomacy = _main.runtime.diplomacy
		if diplomacy != null and joint_banner.reserves_notice(diplomacy, _ff(), _main.match_tick):
			pos.y += 228
	if _faction_popup.custom_minimum_size.x != w:
		if docked:
			# Measure wraps before the first deferred Container layout.
			_popup_body.size.x = w - _faction_popup.get_theme_stylebox("panel").get_minimum_size().x
		_popup_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if docked else TextServer.AUTOWRAP_OFF
		_popup_body.add_theme_font_size_override("font_size", 15 if docked else 14)
		_popup_body.add_theme_constant_override("line_spacing", 6 if docked else 3)
		_popup_title.add_theme_font_size_override("font_size", 17 if docked else 15)
		_faction_popup.custom_minimum_size = Vector2(w, 0)
	_faction_popup.reset_size()
	if docked:
		_command_panel.hide()
		pos.y = clampf(pos.y, 92, maxf(92, _view_size.y - _faction_popup.size.y - 50))
	_faction_popup.position = pos


func _refresh_popup() -> void:
	if _faction_popup == null or not _faction_popup.visible or _info_faction < 0:
		return
	var f: int = _info_faction
	var runtime = _main.runtime
	var fc: int = int(runtime.faction_count)
	if f >= fc:
		close_faction_popup()
		return
	var counts: Dictionary = runtime.battlefield.count_cells_by_team() if runtime.battlefield != null else {}
	var total: int = int(_main._battlefield_total_cells())
	var shares: int = int(counts.get(f, 0))
	var pct: float = 0.0 if total <= 0 else 100.0 * float(shares) / float(total)
	var alive: bool = not _is_eliminated(f)
	var docked: bool = runtime.current_layout.has("court_column")
	var controller: String = "AI"
	if runtime.ai_state != null:
		var kind: int = int(runtime.ai_state.controller_kind[f])
		if kind == int(FactionAIState.Controller.HUMAN):
			controller = "人类"
		elif kind == int(FactionAIState.Controller.SCRIPT):
			controller = "脚本"
	var role: String = ""
	if f == _ff():
		role = " · 我方"
	elif f == int(runtime.observed_faction):
		role += " · 观察"
	_popup_title.text = "%s · %s%s" % [_faction_name(f), _main.commander_name(f), role]
	_popup_title.add_theme_color_override("font_color", GameConfig.faction_color(f).lightened(0.35))
	var lines: Array[String] = []
	if docked:
		var identity: String = runtime.contest.visible_role(f, _ff(), alive)
		if identity == "未明":
			identity = "身份未明"
		lines.append("%s  ·  %s  ·  %s" % [controller, "存活" if alive else "出局", identity])
		lines.append("领土 %s   %d/%d" % [RuntimeHudController.format_share(pct), shares, total])
	else:
		lines.append("控制：%s · 领土：%d%%（%d/%d）" % [controller, int(round(pct)), shares, total])
		lines.append("状态：%s" % ("存活" if alive else "已淘汰"))
	if runtime.development != null:
		var mode: int = clampi(int(runtime.development.mode(f)), 0, 2)
		lines.append("发展方向：%s" % DIRECTION_LABELS[mode])
	var chamber = runtime.chambers.get(f)
	var balls: int = chamber.balls.size() if chamber != null and is_instance_valid(chamber) else 0
	var inventory := "火力 %d     储备 %d\n建材 %d     弹珠 %d/%d" if docked else "火力 %d · 储备 %d · 建材 %d · 球 %d/%d"
	lines.append(inventory % [
		_main.get_faction_fire_inventory(f),
		int(runtime.development.reserve_balance(f)) if runtime.development != null else 0,
		int(runtime.development.material_balance(f)) if runtime.development != null else 0,
		balls, GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER,
	])
	var primary = runtime.turrets.get(f)
	var primary_text: String = "已毁"
	if primary != null and is_instance_valid(primary):
		primary_text = "Lv.%d" % (int(primary.upgrade_level) + 1) if not bool(primary.is_destroyed) else "已毁"
	var aux_text: String = "未建"
	var aux_id: int = int(runtime.development.auxiliary_id(f)) if runtime.development != null else 0
	if aux_id > 0:
		var aux = runtime.combat_turrets.get(aux_id)
		aux_text = "Lv.%d" % (int(aux.upgrade_level) + 1) if aux != null and is_instance_valid(aux) and not bool(aux.is_destroyed) else "已毁"
	var guns := "主炮 %s   副炮 %s" if docked else "主炮台：%s · 副炮台：%s"
	lines.append(guns % [primary_text, aux_text])
	if runtime.diplomacy != null:
		var dsum: Dictionary = _main.get_diplomacy_summary(f)
		var ally: int = int(dsum.get("ally", -1))
		var diplo_line: String = "外交："
		if ally >= 0:
			diplo_line += "盟友 %s" % _faction_name(ally)
			if int(dsum.get("protection_remaining", 0)) > 0:
				diplo_line += "（保护 %ds）" % ceili(float(dsum.get("protection_remaining", 0)) / 60.0)
		else:
			diplo_line += "无盟友"
		if int(dsum.get("pending_in", -1)) >= 0:
			diplo_line += " · 收到 %s 提案" % _faction_name(int(dsum.get("pending_in", -1)))
		elif int(dsum.get("pending_out", -1)) >= 0:
			diplo_line += " · 已向 %s 提议" % _faction_name(int(dsum.get("pending_out", -1)))
		lines.append(diplo_line)
	if runtime.local_gravity != null:
		var gs: Dictionary = _main.get_local_gravity_summary(f)
		var gtext: String = "就绪"
		if bool(gs.get("active", false)):
			gtext = "生效中 %ds" % ceili(float(gs.get("remaining_ticks", 0)) / 60.0)
		elif int(gs.get("cooldown_remaining", 0)) > 0:
			gtext = "冷却 %ds" % ceili(float(gs.get("cooldown_remaining", 0)) / 60.0)
		elif str(gs.get("block", "")) == "reserve":
			gtext = "储备不足"
		lines.append("局部引力：%s" % gtext)
	if docked:
		lines.append("仅查看信息" if f != _ff() else "在指挥区操作我方")
	else:
		lines.append("仅查看信息，不改变控制权限。" if f != _ff() or _ui_mode == "spectate" else "己方操作请使用指挥区。")
	_popup_body.text = "\n".join(lines)
	var can_observe: bool = f != _ff() or _ui_mode == "spectate"
	_popup_observe_btn.visible = can_observe
	_popup_observe_btn.disabled = (int(_main.runtime.observed_faction) == f)
	_popup_observe_btn.text = "当前观察" if _popup_observe_btn.disabled else "设为观察"
	_refit_popup(docked)


func _set_action(key: String, title: String, cost_text: String, detail: String, blocked: bool, reason_text: String = "") -> void:
	var button: Button = _action_buttons.get(key, null)
	var reason: Label = _action_reasons.get(key, null)
	if button != null and is_instance_valid(button):
		button.text = title + (("   %s" % cost_text) if cost_text != "" else "")
		button.disabled = blocked
		button.tooltip_text = reason_text if blocked else (title + "：" + detail)
	if reason != null and is_instance_valid(reason):
		reason.text = reason_text if blocked else detail
		reason.add_theme_color_override("font_color", Color("#c6ad86") if blocked else NeutralThemeScript.TEXT_MUTED)


func _update_direction_hint() -> void:
	if _main.runtime.development == null or _ff() < 0:
		return
	var mode := clampi(_main.runtime.development.mode(_ff()), 0, 2)
	if _court_preview != null and _court_preview.visible:
		_direction_hint.text = ["弹珠仓为炮台补充火力", "积攒储备，购球或发动战术", "积攒建材，建造或升级炮台"][mode]
	else:
		_direction_hint.text = "当前：%s · %s" % [DIRECTION_LABELS[mode], DIRECTION_HINTS[mode]]


func _refresh_command_controls() -> void:
	var f: int = _ff()
	if f < 0 or _main.runtime.development == null:
		return
	var rt = _main.runtime
	var dev = rt.development
	var economy: ReserveEconomy = dev.reserve
	if economy == null:
		return
	var frozen: bool = _main.is_game_over or _main._restore_barrier_active
	var chamber = rt.chambers.get(f)
	var balls: int = chamber.balls.size() if chamber != null and is_instance_valid(chamber) else 0
	_identity_label.text = "◇ %s · %s · 我的阵营" % [_faction_name(f), _main.commander_name(f)]
	_identity_label.add_theme_color_override("font_color", GameConfig.faction_color(f).lightened(0.55))
	_update_battery(f)
	_resource_labels["fire"].text = str(_main.get_faction_fire_inventory(f))
	_resource_labels["reserve"].text = str(dev.reserve_balance(f))
	_resource_labels["materials"].text = str(dev.material_balance(f))
	_resource_labels["balls"].text = "%d/%d" % [balls, GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER]
	_quick_identity.text = "◇ %s · 我方" % _faction_name(f)
	_quick_identity.add_theme_color_override("font_color", GameConfig.faction_color(f).lightened(0.55))
	_quick_resources.text = "火力 %d  储备 %d  建材 %d  球 %d/%d" % [
		_main.get_faction_fire_inventory(f), dev.reserve_balance(f), dev.material_balance(f), balls, GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER,
	]
	var current: int = dev.mode(f)
	for mode_value in range(3):
		var can_enter: bool = dev.can_enter(f, mode_value)
		var blocked: bool = frozen or (mode_value != current and not can_enter)
		var reason_text: String = ""
		if frozen:
			reason_text = "对局暂停或恢复中"
		elif mode_value == current:
			reason_text = "当前发展方向"
		elif not can_enter:
			reason_text = "已建成副炮台后不能再次进入建设（需新方向）"
		for arr in [_direction_buttons, _quick_direction_buttons]:
			if mode_value < arr.size():
				var btn: Button = arr[mode_value]
				if btn != null and is_instance_valid(btn):
					btn.button_pressed = (mode_value == current)
					btn.disabled = blocked
					btn.tooltip_text = reason_text if reason_text != "" else "切换到%s方向" % DIRECTION_LABELS[mode_value]
	_update_direction_hint()

	# Develop actions.
	var add_cost: int = economy.add_ball_cost()
	var ball_block: String = _main._reserve_add_ball_block(f)
	var ball_reason: String = ""
	if ball_block == "mode":
		ball_reason = "需要切换到储备方向"
	elif ball_block == "full":
		ball_reason = "控制球已满（%d/%d）" % [balls, GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER]
	elif ball_block == "jammed":
		ball_reason = "控制室受干扰，暂时无法购买"
	elif ball_block == "damaged":
		ball_reason = "控制室已毁"
	elif ball_block != "":
		ball_reason = "当前不可购买（%s）" % ball_block
	elif dev.reserve_balance(f) < add_cost:
		ball_reason = "储备不足：还差 %d" % (add_cost - dev.reserve_balance(f))
	_set_action("buy_ball", "购买控制球", "%d 储备" % add_cost, "提高持续产能", frozen or ball_reason != "", ball_reason)

	var aux_id: int = int(dev.auxiliary_id(f))
	var build_block: String = _main._construction_build_block(f)
	var build_reason: String = ""
	var construction_cost: int = ConstructionState.COST
	if _main._construction_faction == f:
		build_reason = ""
	elif aux_id > 0:
		build_reason = "副炮台已建成"
	elif build_block == "mode":
		build_reason = "需要切换到建设方向"
	elif build_block == "materials":
		var mats_now: int = dev.material_balance(f)
		build_reason = "建材不足：缺 %d" % maxi(0, construction_cost - mats_now)
	elif build_block == "already_built":
		build_reason = "副炮台已建成"
	elif build_block == "entity_cap":
		build_reason = "副炮台数量已达上限"
	elif build_block == "eliminated":
		build_reason = "阵营已淘汰"
	elif build_block != "":
		build_reason = "当前不可建设（%s）" % build_block
	var building_now: bool = _main._construction_faction == f
	_set_action("build_aux", "取消建设选位" if building_now else "建设副炮台",
		"%d 建材" % construction_cost,
		"新增火力出口与生存保障 · 在地图空闲格选位" if not building_now else "点击棋盘选择位置；Esc/右键取消",
		frozen or (not building_now and build_reason != ""), build_reason)

	var roster = rt.turret_roster
	var primary = rt.turrets.get(f)
	var primary_ok: bool = primary != null and is_instance_valid(primary) and not bool(primary.is_destroyed)
	var primary_lv: int = int(primary.upgrade_level) if primary_ok else 0
	var primary_cost: int = GameConfig.get_turret_upgrade_cost(primary_lv)
	var primary_reason: String = ""
	if not primary_ok:
		primary_reason = "主炮台已毁"
	elif primary_cost <= 0 or primary_lv >= GameConfig.TURRET_UPGRADE_MAX_LEVEL:
		primary_reason = "主炮台已满级"
	elif dev.material_balance(f) < primary_cost:
		primary_reason = "建材不足：还差 %d" % (primary_cost - dev.material_balance(f))
	_set_action("upgrade_primary", "升级主炮台 Lv.%d" % mini(primary_lv + 2, GameConfig.TURRET_UPGRADE_MAX_LEVEL + 1),
		"%d 建材" % primary_cost if primary_cost > 0 else "已满级", "提高发射速度", frozen or primary_reason != "", primary_reason)

	var aux = rt.combat_turrets.get(aux_id) if aux_id > 0 else null
	var aux_ok: bool = aux != null and is_instance_valid(aux) and not bool(aux.is_destroyed)
	var aux_lv: int = int(aux.upgrade_level) if aux_ok else 0
	var aux_cost: int = GameConfig.get_turret_upgrade_cost(aux_lv)
	var aux_reason: String = ""
	if aux_id <= 0:
		aux_reason = "尚未建设副炮台"
	elif not aux_ok:
		aux_reason = "副炮台已毁"
	elif aux_cost <= 0 or aux_lv >= GameConfig.TURRET_UPGRADE_MAX_LEVEL:
		aux_reason = "副炮台已满级"
	elif dev.material_balance(f) < aux_cost:
		aux_reason = "建材不足：还差 %d" % (aux_cost - dev.material_balance(f))
	_set_action("upgrade_aux", "升级副炮台 Lv.%d" % mini(aux_lv + 2, GameConfig.TURRET_UPGRADE_MAX_LEVEL + 1),
		"%d 建材" % aux_cost if aux_cost > 0 else "—", "提高副炮台发射速度", frozen or aux_reason != "", aux_reason)

	# Military actions.
	var fs = rt.fire_system
	var policy_reason: String = ""
	if fs == null:
		policy_reason = "当前模式没有独立火力策略"
	elif frozen:
		policy_reason = "对局暂停或恢复中"
	var stockpiling: bool = _main.is_faction_stockpiling(f)
	var reserve_target: int = _main.get_faction_reserve_target(f)
	_set_action("policy", "火力策略：%s" % ("持续开火" if not stockpiling else "蓄能保留"), "",
		("持续开火：炮台正常消耗火力库存" if not stockpiling else "蓄能保留：库存保留至少 %d 发后再开火" % reserve_target),
		policy_reason != "", policy_reason)

	var flood_reason: String = ""
	var flood_active: bool = false
	var flood_cd: float = 0.0
	var flood_can: bool = false
	var flood_planned: int = 0
	if fs == null:
		flood_reason = "当前模式没有独立火力泄洪"
	else:
		flood_active = bool(fs.flood_active[f])
		flood_cd = float(fs.flood_cooldown_left(f))
		flood_can = bool(fs.can_cast_flood(f).get("ok", false))
		flood_planned = int(fs.flood_plan_amount(f))
		if flood_active:
			flood_reason = "泄洪进行中"
		elif flood_cd > 0.0:
			flood_reason = "冷却中 %d 秒" % ceili(flood_cd)
		elif not flood_can:
			flood_reason = "火力库存不足或没有可用炮台"
		flood_reason = "当前不可泄洪：%s" % flood_reason if flood_reason != "" else ""
	var flood_detail: String = "预计释放 %d 点逻辑火力（当前可用库存的30%%）· 冷却%d秒" % [flood_planned, int(GameConfig.FIRE_FLOOD_COOLDOWN)]
	if flood_planned > 0 and flood_planned <= GameConfig.FIRE_FLOOD_LOW_HINT_AMOUNT:
		flood_detail += " · 库存较低仍会释放并进入完整冷却"
	_set_action("flood", "泄洪（预计 %d）" % flood_planned if flood_planned > 0 else "泄洪", "",
		flood_detail, frozen or flood_reason != "", flood_reason)

	var gravity_reason: String = ""
	var gravity_title: String = "局部引力"
	if rt.local_gravity == null:
		gravity_reason = "当前对局未启用局部引力"
	else:
		var gsum: Dictionary = _main.get_local_gravity_summary(f)
		var gblock: String = str(gsum.get("block", ""))
		var targeting: bool = int(_main._local_gravity_target_faction) == f
		if targeting:
			gravity_title = "取消引力选位"
		elif gblock == "active":
			gravity_reason = "引力场生效中：剩余 %d 秒" % ceili(float(gsum.get("remaining_ticks", 0)) / 60.0)
		elif gblock == "cooldown":
			gravity_reason = "冷却中：剩余 %d 秒" % ceili(float(gsum.get("cooldown_remaining", 0)) / 60.0)
		elif gblock == "reserve":
			var gcost: int = int(gsum.get("cost", GameConfig.LOCAL_GRAVITY_RESERVE_COST))
			gravity_reason = "储备不足：需要 %d，还差 %d" % [gcost, maxi(0, gcost - dev.reserve_balance(f))]
		elif gblock == "dead":
			gravity_reason = "阵营已淘汰或炮台已毁"
		elif gblock == "inactive":
			gravity_reason = "当前不可用"
		elif gblock != "":
			gravity_reason = "当前不可用（%s）" % gblock
		if gravity_title == "局部引力":
			gravity_title = "局部引力（%d 储备）" % int(gsum.get("cost", GameConfig.LOCAL_GRAVITY_RESERVE_COST))
	_set_action("gravity", gravity_title,
		"半径%d格 · %d秒" % [GameConfig.LOCAL_GRAVITY_RADIUS_CELLS, GameConfig.LOCAL_GRAVITY_DURATION_TICKS / 60] if rt.local_gravity != null else "",
		"点击后选择位置释放，改变区域内的弹道", frozen or gravity_reason != "", gravity_reason)

	var blast_cost: int = economy.lucky_blast_cost()
	var blast_block: String = _main._reserve_blast_block(f)
	var blast_reason: String = ""
	if blast_block == "mode":
		blast_reason = "需要切换到储备方向"
	elif blast_block == "reserve":
		blast_reason = "储备不足：还差 %d" % maxi(0, blast_cost - dev.reserve_balance(f))
	elif blast_block == "no_candidates":
		blast_reason = "没有可夺取的敌方领土"
	elif blast_block == "eliminated":
		blast_reason = "阵营已淘汰"
	elif blast_block == "damaged":
		blast_reason = "控制室已毁"
	elif blast_block != "":
		blast_reason = "当前不可使用（%s）" % blast_block
	elif dev.reserve_balance(f) < blast_cost:
		blast_reason = "储备不足：还差 %d" % (blast_cost - dev.reserve_balance(f))
	_set_action("blast", "幸运爆炸", "%d 储备" % blast_cost, "随机夺取附近一片敌方领土", frozen or blast_reason != "", blast_reason)

	if _fire_gear_label != null:
		_fire_gear_label.text = "本局聚合：×%d（开局锁定）" % _main.get_fire_aggregation_weight() if fs != null else ""

	# Diplomacy controls.
	if rt.diplomacy != null and _diplomacy_propose_btn != null:
		var target_id: int = _diplomacy_target.get_selected_id() if _diplomacy_target != null else -1
		var dsum: Dictionary = _main.get_diplomacy_summary(f)
		var terms: Dictionary = _main.get_diplomacy_proposal_terms(f, target_id, _bid(), _objective())
		var terms_ok: bool = bool(terms.get("ok", false))
		var reason_text: String = "" if terms_ok else _diplomacy_reason(str(terms.get("reason", "")), target_id, f)
		_diplomacy_propose_btn.disabled = frozen or not terms_ok
		_diplomacy_propose_btn.text = ("提议结盟 · 补偿 %d 格" % int(terms.get("count", 0))) if terms_ok else "提议结盟"
		_diplomacy_propose_btn.tooltip_text = ("向 %s 提议结盟，割让 %d 格边界土地" % [_faction_name(target_id), int(terms.get("count", 0))]) if terms_ok else ("不可提议：%s" % reason_text)
		var has_pending_in: bool = int(dsum.get("pending_in", -1)) >= 0
		_diplomacy_accept_btn.disabled = frozen or not has_pending_in
		_diplomacy_reject_btn.disabled = frozen or not has_pending_in
		_diplomacy_accept_btn.text = "接受"
		_diplomacy_reject_btn.text = "拒绝"
		if has_pending_in:
			var incoming_proposer: int = int(dsum.get("pending_in", -1))
			var in_terms: Dictionary = _main.get_diplomacy_pending_terms(incoming_proposer, f)
			var in_cells: int = int(in_terms.get("cells", 0))
			var in_prot_sec: float = float(in_terms.get("protection_ticks", GameConfig.DIPLOMACY_PROTECTION_TICKS)) / 60.0
			var in_rem_sec: float = float(in_terms.get("remaining_ticks", 0)) / 60.0
			_diplomacy_terms_label.text = "收到 %s 提案：补偿 %d 格 · 保护期 %d 秒 · 剩余响应 %.1f 秒" % [_faction_name(incoming_proposer), in_cells, int(round(in_prot_sec)), in_rem_sec]
			_diplomacy_accept_btn.text = "接受（%d 格）" % in_cells
		elif int(dsum.get("pending_out", -1)) >= 0:
			var outgoing_target: int = int(dsum.get("pending_out", -1))
			var out_terms: Dictionary = _main.get_diplomacy_pending_terms(f, outgoing_target)
			_diplomacy_terms_label.text = "已向 %s 提议：补偿 %d 格 · 剩余响应 %.1f 秒" % [
				_faction_name(outgoing_target), int(out_terms.get("cells", 0)),
				float(out_terms.get("remaining_ticks", 0)) / 60.0,
			]
		elif not terms_ok and reason_text != "":
			_diplomacy_terms_label.text = "无法向 %s 提议：%s" % [_faction_name(target_id), reason_text]
		else:
			_diplomacy_terms_label.text = "可选择接壤阵营提议结盟；双方各至多一名盟友。"
		var ally: int = int(dsum.get("ally", -1))
		var summary_text: String = "当前：无盟友"
		if ally >= 0:
			summary_text = "盟友：%s" % _faction_name(ally)
			var prot: int = int(dsum.get("protection_remaining", 0))
			if prot > 0:
				summary_text += " · 保护期剩余 %d 秒" % ceili(float(prot) / 60.0)
		_diplomacy_summary_label.text = summary_text
		var can_betray: bool = ally >= 0 and int(dsum.get("protection_remaining", 0)) <= 0
		_diplomacy_betray_btn.disabled = frozen or not can_betray
		_diplomacy_betray_btn.tooltip_text = "背叛盟友：盟约解除，已割让土地不退" if can_betray else ("保护期内无法背叛" if ally >= 0 else "当前没有盟友")
		if _campaign_row != null:
			_refresh_campaign(f, target_id, dsum, terms)
	# Keep an entry point when the terms themselves are off screen.
	var pending_in: int = int(_main.get_diplomacy_summary(f).get("pending_in", -1)) if rt.diplomacy != null else -1
	if _incoming_btn != null:
		_incoming_btn.visible = pending_in >= 0 and (_campaign_row == null or _active_tab != "diplomacy")
		if pending_in >= 0:
			_incoming_btn.text = ("查看%s的结盟提案" if _court_preview != null and _court_preview.visible else "收到 %s 的结盟提案 · 立即查看 →") % _faction_name(pending_in)
	if _quick_incoming_btn != null:
		_quick_incoming_btn.visible = pending_in >= 0
		if pending_in >= 0:
			_quick_incoming_btn.text = "%s 提案" % _faction_name(pending_in)


func _refresh() -> void:
	if _main == null or not is_instance_valid(_main) or _main.runtime == null or not _main.runtime.formal_mode or _main.game_layer == null:
		if is_inside_tree():
			queue_free()
		return
	if _play_mode == FormalMatchConfigScript.PLAY_LAB:
		return
	var f: int = _ff()
	if _ui_mode == "command" and f >= 0 and not _elimination_handled and _is_eliminated(f):
		_elimination_handled = true
		var roster = _main.runtime.turret_roster
		if roster != null and _main.runtime.diplomacy != null:
			var live: Array = roster.live_factions()
			if not live.is_empty():
				_main.set_observed_faction(int(live[0]))
		if _compact:
			_expanded = false
		_refit_dynamic_mode()
	if _eliminated_notice != null and is_instance_valid(_eliminated_notice):
		_eliminated_notice.visible = _ui_mode == "command" and _elimination_handled
	_war_review_button.visible = _main.runtime.war_review != null or _main.has_method("open_war_review")
	_debug_button.text = "调试 开" if bool(_main.player_settings.get("show_performance_info", false)) else "调试 关"
	var event_label = _main._hud_ref("event_log_label")
	if event_label != null and is_instance_valid(event_label):
		_event_button.text = "收起" if event_label.visible else "事件"
	if _command_live():
		if _command_panel != null:
			_command_panel.visible = (not _compact) or _expanded
		if _quick_bar != null:
			_quick_bar.visible = _compact
		if _quick_event_label != null and is_instance_valid(_quick_event_label):
			_field_hint.text = "对局结束  ·  点战报查看回顾" if _main.is_game_over else "点我方蓄火  ·  点敌炮外交  ·  点边境进攻"
			if _main.court_trial != null:
				_field_hint.text = "挑战结束" if _main.is_game_over else "点击门楼集火  ·  同时控制两门 20 秒"
			if _main.bounty_active() and not _main.is_game_over:
				_field_hint.text = _main.court_trial.hint()
			_quick_event_label.text = _main._bottom_event_text_for_ui()
		_refresh_command_controls()
		if _court_dock.visible and _compact:
			_court_dock.refresh(self, _ff())
	else:
		if _command_panel != null:
			_command_panel.visible = false
		if _quick_bar != null:
			_quick_bar.visible = false
	_refresh_popup()
	joint_banner.queue_redraw()
	settlement.refresh()
	field_orders.refresh()
	command_signals.refresh()
	if is_instance_valid(_field_desk):
		_field_desk.refresh()


func _refit_dynamic_mode() -> void:
	# Called when elimination switches the session to spectate-like mode; the
	# board region reclaims any side-panel reservation through Main.
	if _main != null and is_instance_valid(_main) and _main.has_method("_apply_view_size"):
		_main._apply_view_size(_main._view_size)
	else:
		refit(_view_size)


func _process(delta: float) -> void:
	if _battery_view != null and _battery_view.is_visible_in_tree() and _command_live():
		var gun = _main.runtime.turrets.get(_ff())
		var heading := Vector2.ZERO
		if is_instance_valid(gun) and not gun.is_destroyed:
			heading = gun.get_global_transform_with_canvas().x.normalized()
		if _court_preview != null and _court_preview.visible:
			_court_preview.rotation = heading.angle()
			_court_preview.queue_redraw()
		if heading.distance_squared_to(_battery_heading) > 0.001:
			_battery_heading = heading
			_battery_view.queue_redraw()
	_refresh_timer -= delta
	if _refresh_timer > 0.0:
		return
	_refresh_timer = 0.15
	_refresh()
