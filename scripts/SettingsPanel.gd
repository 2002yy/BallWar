extends Control
class_name SettingsPanelController

const PlayerSettingsStoreClass = preload("res://scripts/PlayerSettingsStore.gd")
const NeutralThemeScript = preload("res://scripts/ui/NeutralTheme.gd")

signal settings_changed(settings: Dictionary)

@onready var performance_check: CheckButton = get_node("PanelMargin/MainVBox/PerformanceCheck")
@onready var low_effect_check: CheckButton = get_node("PanelMargin/MainVBox/LowEffectCheck")
@onready var event_log_check: CheckButton = get_node("PanelMargin/MainVBox/EventLogCheck")
@onready var vsync_check: CheckButton = get_node("PanelMargin/MainVBox/VsyncCheck")
@onready var display_mode_option: OptionButton = get_node("PanelMargin/MainVBox/DisplayModeRow/DisplayModeOption")
@onready var fps_option: OptionButton = get_node("PanelMargin/MainVBox/FpsLimitRow/FpsLimitOption")
@onready var master_slider: HSlider = get_node("PanelMargin/MainVBox/MasterVolumeRow/MasterVolumeSlider")
@onready var sfx_slider: HSlider = get_node("PanelMargin/MainVBox/SfxVolumeRow/SfxVolumeSlider")
@onready var music_slider: HSlider = get_node("PanelMargin/MainVBox/MusicVolumeRow/MusicVolumeSlider")
@onready var hint_label: Label = get_node("PanelMargin/MainVBox/HintLabel")

var current_settings: Dictionary = {}
# Dragging a slider fires value_changed per pixel; writing the JSON file that
# often is pointless I/O. The value is applied immediately and only the write is
# deferred until the drag ends (or the panel closes).
var _volume_save_timer: float = 0.0
const VOLUME_SAVE_DELAY := 0.35
var surface_picker: OptionButton


func _ready() -> void:
	_apply_neutral_style(self)
	if OS.has_feature("mobile"):
		display_mode_option.get_parent().hide()
	var bg: ColorRect = get_node_or_null("Bg") as ColorRect
	if bg != null:
		# Opaque slate surface so the panel behind never ghosts through.
		bg.color = Color(0.086, 0.122, 0.162, 0.99)
	var close_btn: Button = get_node_or_null("PanelMargin/MainVBox/CloseButton") as Button
	if close_btn != null:
		close_btn.self_modulate = Color.WHITE
	current_settings = PlayerSettingsStoreClass.load_settings()
	if OS.get_environment("BALLWAR_COURT_STUDY") == "1" and not OS.has_feature("mobile"):
		surface_picker = preload("res://scripts/ui/CourtGlass.gd").selector()
		var title := get_node("PanelMargin/MainVBox/TitleLabel") as Label
		var label := Label.new()
		label.text = "界面材质"
		label.add_theme_font_size_override("font_size", 13)
		label.add_theme_color_override("font_color", NeutralThemeScript.TEXT_MUTED)
		title.add_child(label)
		label.set_anchors_preset(PRESET_CENTER_RIGHT)
		label.position = Vector2(title.size.x - 194, (title.size.y - 20) / 2)
		title.add_child(surface_picker)
		NeutralThemeScript.apply_button(surface_picker, 14)
		surface_picker.set_anchors_preset(PRESET_CENTER_RIGHT)
		surface_picker.position = Vector2(title.size.x - 128, (title.size.y - 28) / 2)
		surface_picker.size = Vector2(128, 28)
		surface_picker.item_selected.connect(_choose_surface)
	_populate_fps_options()
	_populate_display_mode_options()
	_apply_settings_to_controls()
	# V03.2C: 配色名称从战场顶栏撤下来了，改在这里显示。本局配色是开局选定的，
	# 战斗中不给切换入口（切换会动到领土/炮台的呈现状态，不在本阶段范围内）。
	if hint_label != null and is_instance_valid(hint_label):
		hint_label.text = "阵营配色：%s ｜ 音量即时生效并自动保存" % GameConfig.get_palette_name()

	performance_check.toggled.connect(_on_setting_toggled)
	low_effect_check.toggled.connect(_on_setting_toggled)
	event_log_check.toggled.connect(_on_setting_toggled)
	vsync_check.toggled.connect(_on_setting_toggled)
	display_mode_option.item_selected.connect(_on_display_mode_selected)
	fps_option.item_selected.connect(_on_fps_selected)
	master_slider.value_changed.connect(_on_volume_changed)
	sfx_slider.value_changed.connect(_on_volume_changed)
	music_slider.value_changed.connect(_on_volume_changed)
	master_slider.drag_ended.connect(_on_volume_drag_ended)
	sfx_slider.drag_ended.connect(_on_volume_drag_ended)
	music_slider.drag_ended.connect(_on_volume_drag_ended)
	get_node("PanelMargin/MainVBox/CloseButton").pressed.connect(hide_panel)


func _apply_neutral_style(node: Node) -> void:
	if node is Button and not (node is CheckButton):
		NeutralThemeScript.apply_button(node as Button, 13)
	elif node is OptionButton:
		var opt: OptionButton = node as OptionButton
		opt.add_theme_font_size_override("font_size", 12)
		opt.add_theme_color_override("font_color", NeutralThemeScript.TEXT)
	elif node is CheckButton:
		var chk: CheckButton = node as CheckButton
		chk.add_theme_color_override("font_color", NeutralThemeScript.TEXT)
		chk.add_theme_color_override("font_pressed_color", NeutralThemeScript.TEXT)
		chk.add_theme_color_override("font_hover_color", NeutralThemeScript.TEXT)
		chk.add_theme_color_override("font_hover_pressed_color", NeutralThemeScript.TEXT)
	elif node is Label:
		var lbl: Label = node as Label
		if lbl.name == "TitleLabel":
			lbl.add_theme_font_size_override("font_size", 16)
			lbl.add_theme_color_override("font_color", NeutralThemeScript.TEXT)
		elif lbl.name != "HintLabel":
			lbl.add_theme_color_override("font_color", NeutralThemeScript.TEXT_MUTED)
	for child in node.get_children():
		_apply_neutral_style(child)


func _process(delta: float) -> void:
	if _volume_save_timer <= 0.0:
		return
	_volume_save_timer -= delta
	if _volume_save_timer <= 0.0:
		_flush_volume_save()


func _populate_fps_options() -> void:
	fps_option.clear()
	fps_option.add_item("60 FPS", 60)
	fps_option.add_item("120 FPS", 120)
	fps_option.add_item("不限帧", 0)
	fps_option.tooltip_text = "只限制渲染帧率，物理模拟固定 60 Hz"


func _populate_display_mode_options() -> void:
	display_mode_option.clear()
	for i in range(DisplaySettings.WINDOW_MODES.size()):
		display_mode_option.add_item(DisplaySettings.WINDOW_MODE_LABELS[i], i)
	display_mode_option.tooltip_text = "窗口化、最大化或无边框中全屏；选择会保存并在下次启动恢复"


func _select_display_mode(mode_value: String) -> void:
	var normalized: String = DisplaySettings.normalize_window_mode(mode_value)
	var index: int = DisplaySettings.WINDOW_MODES.find(normalized)
	if index < 0 or display_mode_option.item_count <= 0:
		index = 0
	for i in range(display_mode_option.item_count):
		if display_mode_option.get_item_id(i) == index:
			display_mode_option.select(i)
			return
	display_mode_option.select(0)


func sync_surface(mode: int) -> void:
	current_settings.court_surface = PlayerSettingsStoreClass.SURFACES[mode]
	if surface_picker != null:
		surface_picker.select(mode)


func _choose_surface(mode: int) -> void:
	sync_surface(mode)
	PlayerSettingsStoreClass.save_settings(current_settings)
	settings_changed.emit(current_settings.duplicate())


func _apply_settings_to_controls() -> void:
	sync_surface(PlayerSettingsStoreClass.SURFACES.find(current_settings.court_surface))
	performance_check.set_pressed_no_signal(bool(current_settings.get("show_performance_info", false)))
	low_effect_check.set_pressed_no_signal(bool(current_settings.get("low_effect_mode", false)))
	event_log_check.set_pressed_no_signal(bool(current_settings.get("show_event_log", true)))
	vsync_check.set_pressed_no_signal(bool(current_settings.get("vsync_enabled", true)))
	_select_display_mode(DisplaySettings.window_mode_from_settings(current_settings))
	_select_fps(int(current_settings.get("fps_limit", 60)))
	master_slider.set_value_no_signal(_unit(current_settings, "master_volume", 0.7))
	sfx_slider.set_value_no_signal(_unit(current_settings, "sfx_volume", 0.55))
	music_slider.set_value_no_signal(_unit(current_settings, "music_volume", 0.6))


func _select_fps(fps: int) -> void:
	for i in fps_option.item_count:
		if fps_option.get_item_id(i) == fps:
			fps_option.select(i)
			return
	fps_option.select(0)


func _unit(settings: Dictionary, key: String, fallback: float) -> float:
	var raw = settings.get(key, fallback)
	var value: float = float(raw) if (raw is float or raw is int) else fallback
	if not is_finite(value):
		return fallback
	return clampf(value, 0.0, 1.0)


func _on_setting_toggled(_pressed: bool) -> void:
	# (V07-1 fix note) keep the original setting keys/semantics.
	current_settings["show_performance_info"] = performance_check.button_pressed
	current_settings["low_effect_mode"] = low_effect_check.button_pressed
	current_settings["show_event_log"] = event_log_check.button_pressed
	current_settings["vsync_enabled"] = vsync_check.button_pressed
	PlayerSettingsStoreClass.save_settings(current_settings)
	settings_changed.emit(current_settings.duplicate())


func _on_fps_selected(index: int) -> void:
	current_settings["fps_limit"] = fps_option.get_item_id(index)
	PlayerSettingsStoreClass.save_settings(current_settings)
	settings_changed.emit(current_settings.duplicate())


func _on_display_mode_selected(index: int) -> void:
	var item_id: int = display_mode_option.get_item_id(index)
	if item_id < 0 or item_id >= DisplaySettings.WINDOW_MODES.size():
		return
	current_settings["window_mode"] = DisplaySettings.WINDOW_MODES[item_id]
	PlayerSettingsStoreClass.save_settings(current_settings)
	settings_changed.emit(current_settings.duplicate())


func _on_volume_changed(_value: float) -> void:
	current_settings["master_volume"] = master_slider.value
	current_settings["sfx_volume"] = sfx_slider.value
	current_settings["music_volume"] = music_slider.value
	# Applied at once so the player hears the slider while dragging it.
	settings_changed.emit(current_settings.duplicate())
	_volume_save_timer = VOLUME_SAVE_DELAY


func _on_volume_drag_ended(_value_changed: bool) -> void:
	_flush_volume_save()


func _flush_volume_save() -> void:
	_volume_save_timer = 0.0
	PlayerSettingsStoreClass.save_settings(current_settings)


func show_panel() -> void:
	current_settings = PlayerSettingsStoreClass.load_settings()
	_apply_settings_to_controls()
	visible = true


func hide_panel() -> void:
	if _volume_save_timer > 0.0:
		_flush_volume_save()
	visible = false
