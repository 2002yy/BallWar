extends NinePatchRect

# Use the pipeline plate as a nine-slice without a screen copy by default.
# Only the optional lens samples the table, before the foreground text.
const PLATE = preload("res://assets/ui/court_frost.png")
const LENS = preload("res://scripts/render/CourtLens.gdshader")
const FROST := 0
const LIQUID := 1
const MATTE := 2
const CRYSTAL := 3
const TITANIUM := 4
const PAIRED := 5
const LABELS := ["磨砂玻璃", "液态玻璃", "哑光", "暗色水晶", "钛金烟玻", "分场景搭配"]
const PLATES := [PLATE, null, null, preload("res://assets/ui/court_crystal.png"), preload("res://assets/ui/court_titanium.png")]
var mode := -1
var _lens: ColorRect
var _pointer := Vector2(-120, -120)
var _target := Vector2(-120, -120)


static func selector() -> OptionButton:
	var picker := OptionButton.new()
	picker.name = "SurfacePicker"
	picker.accessibility_name = "界面材质"
	picker.tooltip_text = "分场景搭配 · 主页和专长用水晶，战斗和交涉用钛金\nF6 轮换五种单独材质并保存"
	picker.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	picker.add_theme_font_size_override("font_size", 14)
	var popup := picker.get_popup()
	popup.add_theme_font_size_override("font_size", 16)
	popup.add_theme_constant_override("v_separation", 10)
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color("#12202f")
	panel.border_color = Color("#526e84")
	panel.set_border_width_all(1)
	panel.set_corner_radius_all(8)
	panel.set_content_margin_all(8)
	popup.add_theme_stylebox_override("panel", panel)
	var hover := StyleBoxFlat.new()
	hover.bg_color = Color("#32526a")
	hover.set_corner_radius_all(4)
	popup.add_theme_stylebox_override("hover", hover)
	for label in LABELS:
		picker.add_item(label)
	popup.set_item_tooltip(PAIRED, "主页和专长用暗色水晶，战斗和交涉用钛金烟玻")
	return picker


static func resolve(choice: int, battle: bool) -> int:
	if choice == PAIRED:
		return TITANIUM if battle else CRYSTAL
	return choice


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)
	set_process_input(false)
	texture = PLATE
	for edge in 4:
		set_patch_margin(edge, 18)


func fit(rect: Rect2, variant: int) -> void:
	position = rect.position
	size = rect.size
	visible = variant != MATTE
	if mode != variant:
		mode = variant
		texture = PLATES[mode]
		if mode == LIQUID and _lens == null:
			_lens = ColorRect.new()
			_lens.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_lens.material = ShaderMaterial.new()
			_lens.material.shader = LENS
			_lens.material.set_shader_parameter("pointer", _pointer)
			add_child(_lens)
		if _lens != null:
			_lens.visible = mode == LIQUID
	if mode == LIQUID:
		_lens.size = size
		_lens.material.set_shader_parameter("extent", size)
		_target = get_local_mouse_position()
	set_process_input(mode == LIQUID)
	set_process(mode == LIQUID)


func _input(event: InputEvent) -> void:
	if mode == LIQUID and is_visible_in_tree() and event is InputEventMouseMotion:
		_target = get_global_transform_with_canvas().affine_inverse() * event.position
		set_process(true)


func _process(delta: float) -> void:
	if is_visible_in_tree() and mode == LIQUID:
		if _pointer.distance_squared_to(_target) < 0.25:
			set_process(false)
			return
		if not Rect2(Vector2.ZERO, size).grow(120).has_point(_target):
			_pointer = _target
		else:
			_pointer = _pointer.lerp(_target, 1.0 - exp(-22.0 * delta))
		_lens.material.set_shader_parameter("pointer", _pointer)
	else:
		set_process(false)
