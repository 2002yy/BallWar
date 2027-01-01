extends CanvasLayer
class_name GameHUD

signal faction_card_clicked(faction_id: int)

const SettingsPanelScene = preload("res://scenes/ui/SettingsPanel.tscn")
const NeutralThemeScript = preload("res://scripts/ui/NeutralTheme.gd")
const Glass = preload("res://scripts/ui/CourtGlass.gd")
var _score_glass: Glass
var _plain_scores: StyleBox
var _strip := false
var _field_header := false
var glass_mode := Glass.FROST
var _neutral_styled: bool = false

# O2: real gap between the four faction cards, not a drawn separator.
const CARD_GAP: float = 6.0
const CARD_HINT := "点击查看阵营详情（不改变控制权限）"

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

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_collect_top_bar_nodes()
	_load_settings_panel()
	_apply_neutral_style()


func _apply_neutral_style() -> void:
	if _neutral_styled:
		return
	_neutral_styled = true
	# V07-1 clean neutral top status: no thick mechanical frame / dev clutter.
	NeutralThemeScript.apply_panel(top_panel, false, 14, 0)
	top_panel_bg.color = Color(0.094, 0.133, 0.176, 0.95)
	top_panel_accent.visible = false
	top_panel_header.color = Color(0, 0, 0, 0)
	if stage_label != null:
		stage_label.visible = false
	if mode_label != null:
		mode_label.visible = false
	if leader_label != null:
		leader_label.add_theme_font_size_override("font_size", 15)
		leader_label.add_theme_color_override("font_color", NeutralThemeScript.TEXT_MUTED)
	if timer_label != null:
		timer_label.add_theme_font_size_override("font_size", 19)
		timer_label.add_theme_color_override("font_color", NeutralThemeScript.TEXT)
	top_bar_shell.self_modulate = Color(0, 0, 0, 0)
	for btn in [settings_button, pause_button, exit_button, resume_button, save_exit_button]:
		NeutralThemeScript.apply_button(btn, 13)
	if pause_panel != null:
		NeutralThemeScript.apply_panel(pause_panel, false, 12, 14)
	if winner_label != null:
		winner_label.add_theme_font_size_override("font_size", 28)


func _wire_card_click(segment: Panel, faction_id: int) -> void:
	if segment == null or not is_instance_valid(segment):
		return
	segment.mouse_filter = Control.MOUSE_FILTER_STOP
	for child in segment.get_children():
		if child is ColorRect or child is Label:
			child.mouse_filter = Control.MOUSE_FILTER_IGNORE
	segment.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	segment.tooltip_text = CARD_HINT
	var cb: Callable = Callable(self, "_on_card_gui_input").bind(faction_id)
	if not segment.gui_input.is_connected(cb):
		segment.gui_input.connect(cb)


func _on_card_gui_input(event: InputEvent, faction_id: int) -> void:
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			get_viewport().set_input_as_handled()
			faction_card_clicked.emit(faction_id)

func setup_static(controller_ref, view_size: Vector2, current_layout: Dictionary = {}, mobile_mode: bool = false) -> void:
	var layout: Dictionary = current_layout if not current_layout.is_empty() else LayoutProfiles.get_profile(40)
	var hud_positions: Dictionary = layout.get("hud_positions", {})
	_collect_top_bar_nodes()
	layout_scores(view_size, layout, mobile_mode)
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


func set_score_material(mode: int) -> void:
	glass_mode = mode
	var enabled := (_strip or _field_header) and mode != Glass.MATTE
	if enabled and not is_instance_valid(_score_glass):
		_plain_scores = top_panel.get_theme_stylebox("panel")
		_score_glass = Glass.new()
		top_panel.add_child(_score_glass)
		top_panel.move_child(_score_glass, 0)
	if is_instance_valid(_score_glass):
		top_panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new() if enabled else _plain_scores)
		top_panel_bg.visible = not enabled
		_score_glass.fit(Rect2(Vector2.ZERO, top_panel.size), mode if enabled else Glass.MATTE)


func layout_scores(view_size: Vector2, layout: Dictionary, mobile_mode: bool) -> void:
	var hud_positions: Dictionary = layout.get("hud_positions", {})
	var strip: bool = layout.get("court_strip", false)
	_field_header = layout.has("field_edge")

	var top_panel_rect: Rect2 = hud_positions.get(
		"top_panel_rect",
		Rect2(Vector2((view_size.x - 710.0) * 0.5, 8.0), Vector2(710.0, 98.0 if mobile_mode else 90.0))
	)
	if strip or _field_header:
		# Keep the event buttons clear on the 1120 px desktop.
		var inset := maxf(0, 184 - top_panel_rect.position.x)
		top_panel_rect = top_panel_rect.grow_individual(-inset, 0, -inset, 0)
		top_panel_rect.position.y = LayoutCoordinator.COURT_EDGE
		top_panel_rect.size.y = 72 if _field_header else LayoutCoordinator.COURT_SCORE_H
	top_panel.position = top_panel_rect.position
	top_panel.size = top_panel_rect.size
	# F7 also refits this header without rebuilding the rest of the HUD.
	_layout_side_buttons(view_size, mobile_mode, layout)
	_strip = strip
	set_score_material(Glass.TITANIUM if _field_header else glass_mode)
	top_panel_bg.position = Vector2(4.0, 4.0)
	top_panel_bg.size = top_panel.size - Vector2(8.0, 8.0)
	top_panel_accent.position = Vector2(12.0, 4.0)
	top_panel_accent.size = Vector2(top_panel.size.x - 24.0, 2.0)
	top_panel_header.position = Vector2(10.0, 6.0)
	top_panel_header.size = Vector2(top_panel.size.x - 20.0, 22.0)

	var leader_label_rect: Rect2 = hud_positions.get("leader_label_rect", Rect2(top_panel.position + Vector2(16.0, 4.0), Vector2(176.0, 24.0)))
	if strip:
		leader_label_rect = Rect2(top_panel.position + Vector2(4, 30), Vector2(94, 22))
	elif _field_header:
		leader_label_rect = Rect2(top_panel.position + Vector2(4, 39), Vector2(132, 22))
	leader_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER if strip or _field_header else HORIZONTAL_ALIGNMENT_LEFT
	leader_label.mouse_filter = Control.MOUSE_FILTER_PASS if strip else Control.MOUSE_FILTER_IGNORE
	leader_label.tooltip_text = "按存活阵营实际占地格数排名，百分比会取整。王城胜负由身份目标决定。" if strip else ""
	leader_label.add_theme_font_size_override("font_size", 13 if _field_header else (14 if strip else 15))
	leader_label.position = leader_label_rect.position - top_panel.position
	leader_label.size = leader_label_rect.size

	var timer_label_rect: Rect2 = hud_positions.get("timer_label_rect", Rect2(top_panel.position + Vector2((top_panel.size.x - 110.0) * 0.5, 1.0), Vector2(110.0, 26.0)))
	if strip:
		timer_label_rect = Rect2(top_panel.position + Vector2(4, 4), Vector2(94, 26))
	elif _field_header:
		timer_label_rect = Rect2(top_panel.position + Vector2(4, 9), Vector2(132, 26))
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
	mode_label.add_theme_font_size_override("font_size", 12 if mobile_mode else 14)

	var bar_bg_rect: Rect2 = hud_positions.get(
		"bar_bg_rect",
		Rect2(top_panel.position + Vector2(18.0, 31.0), Vector2(top_panel.size.x - 36.0, float(layout.get("bar_h", 36.0))))
	)
	if strip:
		bar_bg_rect = Rect2(top_panel.position + Vector2(100, 7), Vector2(top_panel.size.x - 112, 44))
	elif _field_header:
		bar_bg_rect = Rect2(top_panel.position + Vector2(140, 7), Vector2(top_panel.size.x - 152, 58))
	top_bar_shell.position = bar_bg_rect.position - top_panel.position
	top_bar_shell.size = bar_bg_rect.size

	var bar_inner_rect: Rect2 = hud_positions.get(
		"bar_inner_rect",
		Rect2(bar_bg_rect.position + Vector2(3.0, 3.0), bar_bg_rect.size - Vector2(6.0, 6.0))
	)
	if strip or _field_header:
		bar_inner_rect = bar_bg_rect
	top_bar_inner.self_modulate.a = 0.0 if strip else 1.0
	top_bar_inner.position = bar_inner_rect.position - bar_bg_rect.position
	top_bar_inner.size = bar_inner_rect.size
	top_bar_total_width = top_bar_inner.size.x
	_ensure_faction_segments(int(layout.get("faction_count", 4)))
	_layout_top_bar_segments(strip, _field_header or layout.has("court_column"))


func update_court_strip(counts: Dictionary, me: int, eliminated: Dictionary, observed: int) -> void:
	# Compare actual cells, including ties. Territory is not the court victory condition.
	var rank := 1
	var tied := false
	var own := int(counts.get(me, 0))
	for f in top_bar_segments:
		var out: bool = eliminated.get(f, false)
		if not out and f != me:
			var cells := int(counts.get(f, 0))
			if cells > own:
				rank += 1
			elif cells == own:
				tied = true
		var segment: Panel = top_bar_segments[f]
		var label: Label = top_bar_name_labels[f]
		var state: Label = top_bar_state_labels[f]
		var share: Label = top_bar_labels[f]
		segment.tooltip_text = "%s  ·  %d 格  ·  %s\n点击查看阵营详情" % [label.text, counts.get(f, 0), state.text]
		segment.get_node("CardBg").visible = f == me or (f == observed and not out)
		if out:
			share.text = "出局"
		elif f == me:
			label.text = "我方"
	leader_label.text = "已出局" if eliminated.get(me, false) else ("领土并列第 %d" if tied else "领土第 %d") % rank
	leader_label.add_theme_color_override("font_color", NeutralThemeScript.TEXT_MUTED)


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
	# setup_static() re-collects nodes on every layout pass (resize, map
	# switch). Preserve canonical cloned faction cards beyond the classic four
	# so they are not orphaned/duplicated; _ensure_faction_segments() prunes
	# cards above the target count afterwards.
	for extra_id in range(4, 8):
		var extra: Node = top_bar_inner.get_node_or_null("FactionSegment_%d" % extra_id)
		if extra is Panel:
			top_bar_segments[extra_id] = extra
			top_bar_labels[extra_id] = extra.get_node_or_null("ValueLabel")
			top_bar_name_labels[extra_id] = extra.get_node_or_null("NameLabel")
			top_bar_state_labels[extra_id] = extra.get_node_or_null("StateLabel")
	for fid in top_bar_segments.keys():
		var seg: Panel = top_bar_segments[fid] as Panel
		if seg != null:
			_wire_card_click(seg, int(fid))

# M1: clone the existing BlueSegment card for factions 4..7 on 6/8-player maps.
# T0 review: when the same HUD is laid out for fewer factions (e.g. a six/eight
# faction layout followed by classic four), cloned cards above the target are
# removed from the bar and the lookup dictionaries so no stale cards remain.
func _ensure_faction_segments(faction_count: int) -> void:
	var target: int = clampi(faction_count, 2, 8)
	if top_bar_segments.is_empty():
		return
	for raw_id in top_bar_segments.keys():
		var existing_id: int = int(raw_id)
		if existing_id < target or existing_id < 4:
			continue
		var stale = top_bar_segments.get(raw_id, null)
		if stale != null and is_instance_valid(stale):
			var stale_parent: Node = stale.get_parent()
			if stale_parent != null:
				stale_parent.remove_child(stale)
			stale.free()
		top_bar_segments.erase(raw_id)
		top_bar_labels.erase(raw_id)
		top_bar_name_labels.erase(raw_id)
		top_bar_state_labels.erase(raw_id)
	var template: Panel = top_bar_segments.get(0, null) as Panel
	for faction_id in range(4, target):
		if top_bar_segments.has(faction_id) and is_instance_valid(top_bar_segments[faction_id]):
			continue
		if template == null or not is_instance_valid(template):
			break
		var seg: Panel = template.duplicate() as Panel
		seg.name = "FactionSegment_%d" % faction_id
		top_bar_inner.add_child(seg)
		top_bar_segments[faction_id] = seg
		top_bar_labels[faction_id] = seg.get_node_or_null("ValueLabel")
		top_bar_name_labels[faction_id] = seg.get_node_or_null("NameLabel")
		top_bar_state_labels[faction_id] = seg.get_node_or_null("StateLabel")
		_wire_card_click(seg, faction_id)


func _layout_top_bar_segments(strip: bool = false, rounded := false) -> void:
	# O2 contract: equal, independent cards with a real 6 px gap. The old
	# version sized each segment by its territory share, which is exactly what
	# forced the fake minimum width - a card must not change size when a faction
	# loses ground. Only the fill inside a card is proportional.
	var factions: Array = top_bar_segments.keys()
	factions.sort()
	var band: Vector2 = top_bar_inner.size
	var count: int = factions.size()
	var card_w: float = (band.x - CARD_GAP * float(count - 1)) / float(count)
	var card_h: float = band.y

	# Two full text rows with a separate territory track between them.
	var dense := count >= 7
	var compact := count > 4
	var pad_x := 4.0 if dense else (5.0 if compact else 8.0)
	if strip:
		pad_x = 5.0
	var track_w := maxf(0.0, card_w - pad_x * 2.0)
	var value_w := 42.0 if strip else minf(58.0, floorf(track_w * 0.54))
	if _field_header:
		value_w = 36 if dense else 44
	var name_w := maxf(0.0, track_w - value_w - 1.0)
	var track_h := clampf(card_h - 39.0, 5.0, 9.0)
	var track_y := 31.0 if strip else ceilf((card_h - track_h) * 0.5)
	var name_h := 24.0 if strip else track_y
	var state_y := track_y + track_h
	var state_h := card_h - state_y
	var name_px := mini(14, floori(name_w * 0.5))
	var x: float = 0.0
	for faction_id in factions:
		var segment: Panel = top_bar_segments.get(faction_id, null)
		if segment == null:
			continue
		segment.position = Vector2(x, 0.0)
		segment.size = Vector2(card_w, card_h)
		segment.self_modulate.a = 0.0 if strip else 0.9
		if not strip:
			segment.tooltip_text = CARD_HINT

		var card_bg: ColorRect = segment.get_node_or_null("CardBg") as ColorRect
		if card_bg != null:
			card_bg.visible = not strip
			card_bg.position = Vector2.ZERO
			card_bg.size = Vector2(card_w, card_h)
			if rounded:
				if card_bg.material == null:
					card_bg.material = ShaderMaterial.new()
					card_bg.material.shader = preload("res://scripts/ui/MapLight.gdshader")
					card_bg.material.set_shader_parameter("lit", false)
					card_bg.material.set_shader_parameter("square", false)
					card_bg.material.set_shader_parameter("inset", 0.0)
					card_bg.material.set_shader_parameter("radius", 8.0)
				card_bg.material.set_shader_parameter("extent", card_bg.size)
			else:
				card_bg.material = null
			card_bg.color = Color(0.137, 0.188, 0.243, 0.94)

		var track: ColorRect = segment.get_node_or_null("Track") as ColorRect
		if track != null:
			track.position = Vector2(pad_x, track_y)
			track.size = Vector2(track_w, track_h)
			track.color = Color(0.075, 0.105, 0.135, 0.94)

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
			name_label.position = Vector2(pad_x, 5.0 if strip else -1.0)
			name_label.size = Vector2(name_w, name_h)
			name_label.text = GameConfig.faction_name(faction_id)
			name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT as HorizontalAlignment
			name_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP as VerticalAlignment
			var font_size := 15 if strip else maxi(11, name_px)
			if _field_header:
				font_size = clampi(floori(name_w / (2.6 if count == 7 else 2.0)), 11, 15)
			name_label.add_theme_font_size_override("font_size", font_size)
			name_label.add_theme_color_override("font_color", GameConfig.faction_color(faction_id).lightened(0.42))

		var value_label: Label = top_bar_labels.get(faction_id, null)
		if value_label != null:
			value_label.position = Vector2(maxf(0.0, card_w - pad_x - value_w), 5.0 if strip else -1.0)
			value_label.size = Vector2(value_w, name_h)
			value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT as HorizontalAlignment
			value_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP as VerticalAlignment
			value_label.add_theme_font_size_override("font_size", 15 if strip else (14 if dense else 16))

		var state_label: Label = top_bar_state_labels.get(faction_id, null)
		if state_label != null:
			state_label.visible = not strip
			state_label.position = Vector2(pad_x, state_y)
			state_label.size = Vector2(maxf(0.0, card_w - pad_x * 2.0), state_h)
			state_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT as HorizontalAlignment
			state_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP as VerticalAlignment
			state_label.add_theme_font_size_override("font_size", 13 if compact else 14)

		if segment.has_node("Separator"):
			(segment.get_node("Separator") as ColorRect).visible = false

		x += card_w + CARD_GAP

func _layout_side_buttons(view_size: Vector2, mobile_mode: bool, current_layout: Dictionary = {}) -> void:
	var side_button_size: Vector2 = current_layout.get("side_button_size", Vector2(114.0, 46.0) if mobile_mode else Vector2(96.0, 42.0))
	var side_button_positions: Dictionary = current_layout.get("side_button_positions", {})
	if current_layout.get("court_strip", false) or _field_header:
		var end: float = view_size.x - (current_layout.field_edge if _field_header else current_layout.court_column.position.x)
		var room := end - top_panel.get_rect().end.x - 8
		side_button_size = Vector2(clampf(floorf((room - 8) / 3), 46, 58), 30)
		var step := side_button_size.x + 4
		var last := Vector2(end - side_button_size.x, 30)
		side_button_positions = {"settings": last - Vector2(2 * step, 0), "pause": last - Vector2(step, 0), "exit": last}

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
	fps_label.add_theme_font_size_override("font_size", 10 if not mobile_mode else 9)

	var default_event_rect := Rect2(
		Vector2(view_size.x - 272.0, view_size.y - 84.0),
		Vector2(260.0, 22.0) if mobile_mode else Vector2(332.0, 24.0)
	)
	var event_label_rect: Rect2 = hud_positions.get("event_label_rect", default_event_rect)
	event_label.position = event_label_rect.position
	event_label.size = event_label_rect.size
	event_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT as HorizontalAlignment
	# V07-0 compact desktop feedback row: keep the text legible inside 18 px.
	event_label.add_theme_font_size_override("font_size", 12 if mobile_mode else 14)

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
	var hud_positions: Dictionary = layout.get("hud_positions", {})
	var event_log_rect: Rect2 = hud_positions.get("event_log_rect", Rect2(Vector2(view_size.x - 290.0 - 10.0, 106.0), Vector2(290.0, 230.0)))
	var btn_size: float = 18.0 if mobile_mode else 20.0
	var toggle_rect: Rect2 = hud_positions.get(
		"event_log_toggle_rect",
		Rect2(Vector2(event_log_rect.position.x - btn_size - 2.0, event_log_rect.position.y + 4.0), Vector2(btn_size, btn_size))
	)
	if not is_instance_valid(event_log_label):
		event_log_label = RichTextLabel.new()
		event_log_label.name = "EventLogLabel"
		event_log_label.process_mode = Node.PROCESS_MODE_ALWAYS
		event_log_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		# Keep the allocated rectangle even when long lines wrap. Follow the
		# newest entry rather than growing across the lower control buttons.
		event_log_label.fit_content = false
		event_log_label.clip_contents = true
		event_log_label.scroll_active = true
		event_log_label.scroll_following = true
		event_log_label.selection_enabled = false
		event_log_label.bbcode_enabled = true
		event_log_label.add_theme_color_override("default_color", Color(0.88, 0.92, 1.0, 0.94))
		event_log_label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.5))
		event_log_label.add_theme_constant_override("shadow_offset_x", 1)
		event_log_label.add_theme_constant_override("shadow_offset_y", 1)
		event_log_label.add_theme_constant_override("shadow_size", 1)
		add_child(event_log_label)
	if not is_instance_valid(event_log_toggle_btn):
		event_log_toggle_btn = Button.new()
		event_log_toggle_btn.name = "EventLogToggle"
		event_log_toggle_btn.text = "◀"
		event_log_toggle_btn.add_theme_color_override("font_color", Color(0.72, 0.82, 1.0))
		event_log_toggle_btn.add_theme_color_override("font_hover_color", Color.WHITE)
		event_log_toggle_btn.self_modulate = Color.WHITE
		event_log_toggle_btn.tooltip_text = "显示/隐藏事件日志"
		event_log_toggle_btn.process_mode = Node.PROCESS_MODE_ALWAYS
		event_log_toggle_btn.pressed.connect(_toggle_event_log)
		add_child(event_log_toggle_btn)

	# setup_static is also called on resize; reuse nodes and preserve their
	# visibility/text while applying the new authoritative rectangles.
	event_log_label.add_theme_font_size_override("normal_font_size", 11 if mobile_mode else 13)
	event_log_label.position = event_log_rect.position
	event_log_label.size = event_log_rect.size
	event_log_toggle_btn.add_theme_font_size_override("font_size", 10 if mobile_mode else 12)
	event_log_toggle_btn.custom_minimum_size = toggle_rect.size
	event_log_toggle_btn.position = toggle_rect.position
	event_log_toggle_btn.size = toggle_rect.size

func _toggle_event_log() -> void:
	if event_log_label == null or not is_instance_valid(event_log_label):
		return
	var visible_now: bool = event_log_label.visible
	event_log_label.visible = not visible_now
	if event_log_toggle_btn != null and is_instance_valid(event_log_toggle_btn):
		event_log_toggle_btn.text = "▶" if event_log_label.visible else "◀"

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
