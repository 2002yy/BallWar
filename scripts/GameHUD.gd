extends CanvasLayer
class_name GameHUD

const SettingsPanelScene = preload("res://scenes/ui/SettingsPanel.tscn")

# O2: real gap between the four faction cards, not a drawn separator.
const CARD_GAP: float = 6.0

@onready var top_panel: Panel = get_node("TopPanel")
@onready var top_panel_bg: ColorRect = get_node("TopPanel/Bg")
@onready var top_panel_accent: ColorRect = get_node("TopPanel/AccentLine")
@onready var top_panel_header: ColorRect = get_node("TopPanel/HeaderStrip")
@onready var leader_label: Label = get_node("TopPanel/LeaderLabel")
@onready var timer_label: Label = get_node("TopPanel/TimerLabel")
@onready var stage_label: Label = get_node("TopPanel/StageLabel")
@onready var mode_label: Label = get_node("TopPanel/ModeLabel")
@onready var top_bar_shell: Panel = get_node("TopPanel/BarBG")
@onready var top_bar_inner: ColorRect = get_node("TopPanel/BarBG/BarInner")

@onready var fps_bg: ColorRect = get_node("FPSBg")
@onready var fps_label: Label = get_node("FPSLabel")
@onready var event_label: Label = get_node("EventLabel")
@onready var settings_button: Button = get_node("SettingsButton")
@onready var pause_button: Button = get_node("PauseButton")
@onready var exit_button: Button = get_node("ExitButton")
@onready var pause_overlay: Control = get_node("PauseOverlay")
@onready var pause_panel: Panel = get_node("PauseOverlay/PausePanel")
@onready var resume_button: Button = get_node("PauseOverlay/PausePanel/ResumeButton")
@onready var save_exit_button: Button = get_node("PauseOverlay/PausePanel/SaveExitButton")
@onready var winner_label: Label = get_node("WinnerLabel")

var settings_panel: Control
var top_bar_segments: Dictionary = {}
var top_bar_labels: Dictionary = {}
var top_bar_name_labels: Dictionary = {}
var top_bar_state_labels: Dictionary = {}
var top_bar_total_width: float = 0.0
var event_log_label: RichTextLabel
var event_log_toggle_btn: Button
var event_log_panel: Panel = null

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_collect_top_bar_nodes()
	_load_settings_panel()

func setup_static(controller_ref, view_size: Vector2, current_layout: Dictionary = {}, mobile_mode: bool = false) -> void:
	var layout: Dictionary = current_layout if not current_layout.is_empty() else LayoutProfiles.get_profile(40)
	var hud_positions: Dictionary = layout.get("hud_positions", {})
	_collect_top_bar_nodes()

	var top_panel_rect: Rect2 = hud_positions.get(
		"top_panel_rect",
		Rect2(Vector2((view_size.x - 710.0) * 0.5, 8.0), Vector2(710.0, 98.0 if mobile_mode else 90.0))
	)
	top_panel.position = top_panel_rect.position
	top_panel.size = top_panel_rect.size
	top_panel_bg.position = Vector2(4.0, 4.0)
	top_panel_bg.size = top_panel.size - Vector2(8.0, 8.0)
	top_panel_accent.position = Vector2(12.0, 4.0)
	top_panel_accent.size = Vector2(top_panel.size.x - 24.0, 2.0)
	top_panel_header.position = Vector2(10.0, 6.0)
	top_panel_header.size = Vector2(top_panel.size.x - 20.0, 22.0)

	var leader_label_rect: Rect2 = hud_positions.get("leader_label_rect", Rect2(top_panel.position + Vector2(16.0, 4.0), Vector2(176.0, 24.0)))
	leader_label.position = leader_label_rect.position - top_panel.position
	leader_label.size = leader_label_rect.size

	var timer_label_rect: Rect2 = hud_positions.get("timer_label_rect", Rect2(top_panel.position + Vector2((top_panel.size.x - 110.0) * 0.5, 1.0), Vector2(110.0, 26.0)))
	timer_label.position = timer_label_rect.position - top_panel.position
	timer_label.size = timer_label_rect.size

	var stage_label_rect: Rect2 = hud_positions.get("stage_label_rect", Rect2(top_panel.position + Vector2(top_panel.size.x - 182.0, 4.0), Vector2(168.0, 24.0)))
	stage_label.position = stage_label_rect.position - top_panel.position
	stage_label.size = stage_label_rect.size

	# V03.2C: match mode moved out of the event log header and into this row.
	# It is fixed for the whole match, so it is written once here, not per frame.
	var mode_label_rect: Rect2 = hud_positions.get("mode_label_rect", Rect2(top_panel.position + Vector2(top_panel.size.x - 128.0, 6.0), Vector2(112.0, 22.0)))
	mode_label.position = mode_label_rect.position - top_panel.position
	mode_label.size = mode_label_rect.size
	mode_label.text = "· %s" % RuntimeHudController.mode_short_name()
	mode_label.add_theme_font_size_override("font_size", 12 if mobile_mode else 13)

	var bar_bg_rect: Rect2 = hud_positions.get(
		"bar_bg_rect",
		Rect2(top_panel.position + Vector2(18.0, 31.0), Vector2(top_panel.size.x - 36.0, float(layout.get("bar_h", 36.0))))
	)
	top_bar_shell.position = bar_bg_rect.position - top_panel.position
	top_bar_shell.size = bar_bg_rect.size

	var bar_inner_rect: Rect2 = hud_positions.get(
		"bar_inner_rect",
		Rect2(bar_bg_rect.position + Vector2(3.0, 3.0), bar_bg_rect.size - Vector2(6.0, 6.0))
	)
	top_bar_inner.position = bar_inner_rect.position - bar_bg_rect.position
	top_bar_inner.size = bar_inner_rect.size
	top_bar_total_width = top_bar_inner.size.x
	_layout_top_bar_segments(mobile_mode)

	_layout_side_buttons(view_size, mobile_mode, layout)
	_layout_bottom_hud(view_size, mobile_mode, layout)
	_try_attach_event_log(layout, view_size, mobile_mode)
	_layout_pause_overlay(view_size)

	var winner_label_rect: Rect2 = hud_positions.get("winner_label_rect", Rect2(Vector2(0.0, float(layout.get("winner_y", 666.0))), Vector2(view_size.x, 34.0)))
	winner_label.position = winner_label_rect.position
	winner_label.size = winner_label_rect.size

	_connect_if_available(settings_button, controller_ref, "_toggle_settings_panel")
	_connect_if_available(pause_button, controller_ref, "_toggle_pause")
	_connect_if_available(exit_button, controller_ref, "_save_and_exit_to_menu")
	_connect_if_available(resume_button, controller_ref, "_toggle_pause")
	_connect_if_available(save_exit_button, controller_ref, "_save_and_exit_to_menu")

func get_static_parts() -> Dictionary:
	return {
		"ui_canvas": self,
		"top_bar_segments": top_bar_segments,
		"top_bar_labels": top_bar_labels,
		"top_bar_name_labels": top_bar_name_labels,
		"top_bar_state_labels": top_bar_state_labels,
		"top_bar_total_width": top_bar_total_width,
		"winner_label": winner_label,
		"pause_overlay": pause_overlay,
		"pause_button": pause_button,
		"exit_button": exit_button,
		"fps_label": fps_label,
		"fps_bg": fps_bg,
		"settings_button": settings_button,
		"settings_panel": settings_panel,
		"leader_label": leader_label,
		"timer_label": timer_label,
		"stage_label": stage_label,
		"event_label": event_label,
		"event_log_label": event_log_label,
		"event_log_toggle_btn": event_log_toggle_btn,
	}

func setup_side_buttons(controller_ref) -> void:
	_connect_if_available(settings_button, controller_ref, "_toggle_settings_panel")
	_connect_if_available(pause_button, controller_ref, "_toggle_pause")
	_connect_if_available(exit_button, controller_ref, "_save_and_exit_to_menu")

func _collect_top_bar_nodes() -> void:
	top_bar_segments = {
		GameConfig.Faction.BLUE: get_node("TopPanel/BarBG/BarInner/BlueSegment"),
		GameConfig.Faction.RED: get_node("TopPanel/BarBG/BarInner/RedSegment"),
		GameConfig.Faction.GREEN: get_node("TopPanel/BarBG/BarInner/GreenSegment"),
		GameConfig.Faction.YELLOW: get_node("TopPanel/BarBG/BarInner/YellowSegment"),
	}
	top_bar_labels = {
		GameConfig.Faction.BLUE: get_node("TopPanel/BarBG/BarInner/BlueSegment/ValueLabel"),
		GameConfig.Faction.RED: get_node("TopPanel/BarBG/BarInner/RedSegment/ValueLabel"),
		GameConfig.Faction.GREEN: get_node("TopPanel/BarBG/BarInner/GreenSegment/ValueLabel"),
		GameConfig.Faction.YELLOW: get_node("TopPanel/BarBG/BarInner/YellowSegment/ValueLabel"),
	}
	top_bar_name_labels = {
		GameConfig.Faction.BLUE: get_node("TopPanel/BarBG/BarInner/BlueSegment/NameLabel"),
		GameConfig.Faction.RED: get_node("TopPanel/BarBG/BarInner/RedSegment/NameLabel"),
		GameConfig.Faction.GREEN: get_node("TopPanel/BarBG/BarInner/GreenSegment/NameLabel"),
		GameConfig.Faction.YELLOW: get_node("TopPanel/BarBG/BarInner/YellowSegment/NameLabel"),
	}
	top_bar_state_labels = {
		GameConfig.Faction.BLUE: get_node("TopPanel/BarBG/BarInner/BlueSegment/StateLabel"),
		GameConfig.Faction.RED: get_node("TopPanel/BarBG/BarInner/RedSegment/StateLabel"),
		GameConfig.Faction.GREEN: get_node("TopPanel/BarBG/BarInner/GreenSegment/StateLabel"),
		GameConfig.Faction.YELLOW: get_node("TopPanel/BarBG/BarInner/YellowSegment/StateLabel"),
	}

func _layout_top_bar_segments(mobile_mode: bool = false) -> void:
	# O2 contract: four equal, independent cards with a real 6 px gap. The old
	# version sized each segment by its territory share, which is exactly what
	# forced the fake minimum width - a card must not change size when a faction
	# loses ground. Only the fill inside a card is proportional.
	var factions: Array = [GameConfig.Faction.BLUE, GameConfig.Faction.RED,
		GameConfig.Faction.GREEN, GameConfig.Faction.YELLOW]
	var band: Vector2 = top_bar_inner.size
	var count: int = factions.size()
	var card_w: float = (band.x - CARD_GAP * float(count - 1)) / float(count)
	var card_h: float = band.y

	# V03.2C card anatomy. The track width is deliberately unchanged
	# (card_w - 16 = 146.5 px), so 24 % is still ~35 px: the length was always
	# right, what was wrong was a 7 px bar sitting on the text like an underline.
	# Height and breathing room are what changed.
	#
	#   3 .. 3+name_h    name (left) / percentage (right)
	#   track_y .. +9    full track well
	#   state_y .. +12   turret state
	var pad_x: float = 8.0
	var track_w: float = maxf(0.0, card_w - pad_x * 2.0)
	var track_h: float = clampf(round(card_h * 0.21), 8.0, 10.0)
	var state_h: float = clampf(card_h * 0.27, 11.0, 13.0)
	var track_y: float = card_h - 2.0 - state_h - 3.0 - track_h
	var name_h: float = maxf(12.0, track_y - 3.0 - 2.0)
	var state_y: float = card_h - 2.0 - state_h
	var x: float = 0.0
	for faction_id in factions:
		var segment: Panel = top_bar_segments.get(faction_id, null)
		if segment == null:
			continue
		segment.position = Vector2(x, 0.0)
		segment.size = Vector2(card_w, card_h)

		var card_bg: ColorRect = segment.get_node_or_null("CardBg") as ColorRect
		if card_bg != null:
			card_bg.position = Vector2.ZERO
			card_bg.size = Vector2(card_w, card_h)

		var track: ColorRect = segment.get_node_or_null("Track") as ColorRect
		if track != null:
			track.position = Vector2(pad_x, track_y)
			track.size = Vector2(track_w, track_h)

		var fill: ColorRect = segment.get_node("Fill") as ColorRect
		fill.position = track.position if track != null else Vector2(pad_x, track_y)
		fill.size = Vector2(0.0, track_h)
		fill.color = GameConfig.faction_color(faction_id)

		var gloss: ColorRect = segment.get_node_or_null("Gloss") as ColorRect
		if gloss != null:
			gloss.position = fill.position
			gloss.size = Vector2(0.0, maxf(2.0, floorf(track_h * 0.30)))

		var bottom_shadow: ColorRect = segment.get_node_or_null("BottomShadow") as ColorRect
		if bottom_shadow != null:
			bottom_shadow.visible = false

		var name_label: Label = top_bar_name_labels.get(faction_id, null)
		if name_label != null:
			name_label.position = Vector2(pad_x, 2.0)
			name_label.size = Vector2(maxf(0.0, card_w - 82.0), name_h)
			name_label.text = GameConfig.faction_name(faction_id)
			name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT as HorizontalAlignment
			name_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP as VerticalAlignment
			name_label.add_theme_font_size_override("font_size", 11 if mobile_mode else 11)
			name_label.add_theme_color_override("font_color", GameConfig.faction_color(faction_id).lightened(0.56))

		var value_label: Label = top_bar_labels.get(faction_id, null)
		if value_label != null:
			value_label.position = Vector2(maxf(0.0, card_w - 82.0), 0.0)
			value_label.size = Vector2(74.0, name_h + 3.0)
			value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT as HorizontalAlignment
			value_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP as VerticalAlignment
			value_label.add_theme_font_size_override("font_size", 17 if mobile_mode else 17)

		var state_label: Label = top_bar_state_labels.get(faction_id, null)
		if state_label != null:
			state_label.position = Vector2(pad_x, state_y)
			state_label.size = Vector2(maxf(0.0, card_w - pad_x * 2.0), state_h)
			state_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT as HorizontalAlignment
			state_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP as VerticalAlignment
			state_label.add_theme_font_size_override("font_size", 10 if mobile_mode else 10)

		if segment.has_node("Separator"):
			(segment.get_node("Separator") as ColorRect).visible = false

		x += card_w + CARD_GAP

func _layout_side_buttons(view_size: Vector2, mobile_mode: bool, current_layout: Dictionary = {}) -> void:
	var side_button_size: Vector2 = current_layout.get("side_button_size", Vector2(114.0, 46.0) if mobile_mode else Vector2(96.0, 42.0))
	var side_button_positions: Dictionary = current_layout.get("side_button_positions", {})

	_apply_button_layout(settings_button, side_button_positions.get("settings", Vector2(view_size.x - side_button_size.x - 18.0, 84.0)), side_button_size)
	_apply_button_layout(pause_button, side_button_positions.get("pause", Vector2(settings_button.position.x, settings_button.position.y + side_button_size.y + 8.0)), side_button_size)
	_apply_button_layout(exit_button, side_button_positions.get("exit", Vector2(settings_button.position.x, pause_button.position.y + side_button_size.y + 8.0)), side_button_size)

	if settings_panel != null and is_instance_valid(settings_panel):
		var hud_positions: Dictionary = current_layout.get("hud_positions", {})
		var default_rect := Rect2(settings_button.position, Vector2(278.0, 92.0) if mobile_mode else Vector2(286.0, 96.0))
		var settings_panel_rect: Rect2 = hud_positions.get("settings_panel_rect", default_rect)
		settings_panel.position = settings_panel_rect.position
		settings_panel.size = settings_panel_rect.size
		if settings_panel.has_signal("settings_changed"):
			settings_panel.size.y = maxf(settings_panel.size.y, 168.0)

func _layout_bottom_hud(view_size: Vector2, mobile_mode: bool, current_layout: Dictionary = {}) -> void:
	var hud_positions: Dictionary = current_layout.get("hud_positions", {})
	# Positions come from LayoutCoordinator, never from here: the bottom row was
	# moved below the tallest arena there, so the HUD keeps honouring one source
	# of geometry. Only alignment and type size are local.
	var fps_bg_rect: Rect2 = hud_positions.get("fps_bg_rect", Rect2(Vector2(396.0, 652.0), Vector2(714.0, 30.0)))
	fps_bg.position = fps_bg_rect.position
	fps_bg.size = fps_bg_rect.size
	# 可见性不在这里决定。这里是几何函数，每次 resize 都会跑；以前它无条件写
	# visible = not mobile_mode，会把玩家在设置里关掉的开发读数又打开。
	# 唯一的所有者是 Main._apply_performance_setting()。

	var fps_label_rect: Rect2 = hud_positions.get("fps_label_rect", Rect2(Vector2(402.0, 649.0), Vector2(702.0, 24.0)))
	fps_label.position = fps_label_rect.position
	fps_label.size = fps_label_rect.size
	fps_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT as HorizontalAlignment
	fps_label.add_theme_font_size_override("font_size", 10)

	var default_event_rect := Rect2(
		Vector2(view_size.x - 272.0, view_size.y - 84.0),
		Vector2(260.0, 22.0) if mobile_mode else Vector2(332.0, 24.0)
	)
	var event_label_rect: Rect2 = hud_positions.get("event_label_rect", default_event_rect)
	event_label.position = event_label_rect.position
	event_label.size = event_label_rect.size
	event_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT as HorizontalAlignment

func _layout_pause_overlay(view_size: Vector2) -> void:
	pause_overlay.position = Vector2.ZERO
	pause_overlay.size = view_size
	var dimmer: ColorRect = pause_overlay.get_node("Dimmer") as ColorRect
	dimmer.size = view_size
	pause_panel.position = Vector2((view_size.x - pause_panel.size.x) * 0.5, (view_size.y - pause_panel.size.y) * 0.5)

func _apply_button_layout(button: Button, position_value: Vector2, size_value: Vector2) -> void:
	button.position = position_value
	button.size = size_value

func _try_attach_event_log(layout: Dictionary, view_size: Vector2, mobile_mode: bool) -> void:
	if has_node("EventLogLabel"):
		event_log_label = get_node("EventLogLabel") as RichTextLabel
		if is_instance_valid(event_log_label):
			return

	event_log_label = RichTextLabel.new()
	event_log_label.name = "EventLogLabel"
	event_log_label.process_mode = Node.PROCESS_MODE_ALWAYS
	event_log_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	event_log_label.scroll_active = false
	event_log_label.selection_enabled = false
	event_log_label.bbcode_enabled = true
	event_log_label.fit_content = true

	var hud_positions: Dictionary = layout.get("hud_positions", {})
	var event_log_rect: Rect2 = hud_positions.get(
		"event_log_rect",
		Rect2(Vector2(10.0, maxf(10.0, view_size.y - 270.0)), Vector2(view_size.x - 20.0, 216.0))
	)

	# 独立面板：日志不再是浮在画面上的裸文字。它从底栏事件行向上展开，
	# 位置由 LayoutCoordinator 保证不压控制仓与交互按钮（见那里的注释）。
	event_log_panel = Panel.new()
	event_log_panel.name = "EventLogPanel"
	event_log_panel.process_mode = Node.PROCESS_MODE_ALWAYS
	event_log_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = Color(0.035, 0.048, 0.075, 0.97)
	panel_style.border_color = Color(0.26, 0.34, 0.46, 0.90)
	panel_style.set_border_width_all(1)
	panel_style.set_corner_radius_all(5)
	event_log_panel.add_theme_stylebox_override("panel", panel_style)
	event_log_panel.position = event_log_rect.position
	event_log_panel.size = event_log_rect.size
	event_log_panel.visible = false
	add_child(event_log_panel)

	# fit_content 关掉：面板高度固定，文字在里面换行并裁切，不会顶出面板。
	event_log_label.fit_content = false
	event_log_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	event_log_label.position = event_log_rect.position + Vector2(10.0, 8.0)
	event_log_label.size = Vector2(maxf(40.0, event_log_rect.size.x - 20.0), maxf(20.0, event_log_rect.size.y - 16.0))
	event_log_label.add_theme_font_size_override("normal_font_size", 11 if mobile_mode else 13)
	event_log_label.add_theme_color_override("default_color", Color(0.88, 0.92, 1.0, 0.94))
	event_log_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.5))
	event_log_label.add_theme_constant_override("shadow_offset_x", 1)
	event_log_label.add_theme_constant_override("shadow_offset_y", 1)
	event_log_label.add_theme_constant_override("shadow_size", 1)
	event_log_label.visible = false
	add_child(event_log_label)

	# 开关在底栏事件行右端：位置由布局给，不再自己从面板左缘倒推
	# （倒推就是当初把它压到控制仓上的写法）。
	var btn_size: float = 18.0 if mobile_mode else 20.0
	var toggle_rect: Rect2 = hud_positions.get(
		"event_log_toggle_rect",
		Rect2(Vector2(maxf(10.0, view_size.x - 30.0), maxf(10.0, view_size.y - 48.0)), Vector2(btn_size, btn_size))
	)
	event_log_toggle_btn = Button.new()
	event_log_toggle_btn.name = "EventLogToggle"
	event_log_toggle_btn.text = "▲"
	event_log_toggle_btn.position = toggle_rect.position
	event_log_toggle_btn.size = toggle_rect.size
	event_log_toggle_btn.add_theme_font_size_override("font_size", 11 if mobile_mode else 13)
	event_log_toggle_btn.add_theme_color_override("font_color", Color(0.88, 0.94, 1.0))
	event_log_toggle_btn.add_theme_color_override("font_hover_color", Color.WHITE)
	# 提亮：alpha 0.70 的深蓝在底栏黑底上几乎看不见（实测对比度过低）。
	event_log_toggle_btn.self_modulate = Color(0.14, 0.21, 0.34, 0.96)
	event_log_toggle_btn.tooltip_text = "显示/隐藏事件日志"
	event_log_toggle_btn.process_mode = Node.PROCESS_MODE_ALWAYS
	event_log_toggle_btn.pressed.connect(_toggle_event_log)
	add_child(event_log_toggle_btn)

func _toggle_event_log() -> void:
	if event_log_label == null or not is_instance_valid(event_log_label):
		return
	var visible_now: bool = event_log_label.visible
	event_log_label.visible = not visible_now
	if event_log_panel != null and is_instance_valid(event_log_panel):
		event_log_panel.visible = event_log_label.visible
	if event_log_toggle_btn != null and is_instance_valid(event_log_toggle_btn):
		event_log_toggle_btn.text = "▼" if event_log_label.visible else "▲"

func update_event_log(log_text: String) -> void:
	if event_log_label == null or not is_instance_valid(event_log_label):
		return
	event_log_label.text = log_text

func _load_settings_panel() -> void:
	settings_panel = SettingsPanelScene.instantiate()
	settings_panel.name = "SettingsPanel"
	add_child(settings_panel)

func _connect_if_available(button: Button, controller_ref, method_name: String) -> void:
	if button == null or controller_ref == null or not controller_ref.has_method(method_name):
		return
	var target := Callable(controller_ref, method_name)
	if not button.pressed.is_connected(target):
		button.pressed.connect(target)
