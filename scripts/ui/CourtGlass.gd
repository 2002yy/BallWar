extends NinePatchRect

# Use the pipeline plate as a nine-slice without a screen copy by default.
# Only the optional lens samples the table, before the foreground text.
const PLATE = preload("res://assets/ui/court_frost.png")
const LENS = preload("res://scripts/render/CourtLens.gdshader")
const FROST := 0
const LIQUID := 1
const MATTE := 2
const LABELS := ["磨砂玻璃", "液态玻璃", "哑光"]
var mode := -1
var _lens: ColorRect
var _pointer := Vector2(-120, -120)
var _target := Vector2(-120, -120)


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
		texture = PLATE if mode == FROST else null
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
