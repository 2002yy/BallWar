extends Control

# The left rail and board share brass corner marks. The divider follows the
# layout coordinator so the decorations never need to own an input region.

const MechThemeScript = preload("res://scripts/ui/MechTheme.gd")

var divider_x := 0.0
const Glass = preload("res://scripts/ui/CourtGlass.gd")
var _plate: Glass


func set_surface(mode: int) -> void:
	mode = Glass.resolve(mode, false)
	if _plate == null:
		_plate = Glass.new()
		_plate.show_behind_parent = true
		add_child(_plate)
		resized.connect(_fit_surface)
	_plate.fit(Rect2(Vector2.ZERO, size).grow(-inset), mode)
	queue_redraw()


func _fit_surface() -> void:
	_plate.fit(Rect2(Vector2.ZERO, size).grow(-inset), _plate.mode)

@export var corner_cut: float = 30.0
@export var inset: float = 3.0
@export var show_lamps: bool = true
@export var show_hazard: bool = true
@export var show_vents: bool = true


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	resized.connect(queue_redraw)
	queue_redraw()


func _round_rect(r: Rect2, radius: float) -> PackedVector2Array:
	var rad: float = clampf(radius, 0.0, minf(r.size.x, r.size.y) * 0.5)
	var pts := PackedVector2Array()
	var corners: Array = [
		[Vector2(r.end.x - rad, r.position.y + rad), -PI * 0.5, 0.0],
		[Vector2(r.end.x - rad, r.end.y - rad), 0.0, PI * 0.5],
		[Vector2(r.position.x + rad, r.end.y - rad), PI * 0.5, PI],
		[Vector2(r.position.x + rad, r.position.y + rad), PI, PI * 1.5],
	]
	for corner in corners:
		var center: Vector2 = corner[0]
		var a0: float = float(corner[1])
		var a1: float = float(corner[2])
		for i in range(5):
			var a: float = a0 + (a1 - a0) * float(i) / 4.0
			pts.append(center + Vector2(cos(a), sin(a)) * rad)
	return pts


func _closed(points: PackedVector2Array) -> PackedVector2Array:
	var out := points.duplicate()
	out.append(points[0])
	return out


func _draw() -> void:
	if size.x < 8.0 || size.y < 8.0:
		return
	var outer := Rect2(Vector2(inset, inset), size - Vector2(inset, inset) * 2.0)
	if _plate != null:
		if _plate.mode == Glass.MATTE:
			var matte := StyleBoxFlat.new()
			matte.bg_color = MechThemeScript.PLATE
			matte.set_corner_radius_all(15)
			draw_style_box(matte, outer)
		if divider_x > 0:
			var line := roundf(divider_x)
			var rail := StyleBoxFlat.new()
			rail.set_corner_radius_all(12)
			rail.bg_color = Color("#070f1d48")
			draw_style_box(rail, Rect2(12, 12, line - 12, size.y - 58))
			draw_line(Vector2(line, 18), Vector2(line, size.y - 48), Color("#abdbef40"))
		return
	var radius: float = clampf(corner_cut * 0.55, 10.0, 20.0)
	var style := StyleBoxFlat.new()
	style.bg_color = MechThemeScript.PLATE
	style.border_color = MechThemeScript.EDGE
	style.set_border_width_all(1)
	style.set_corner_radius_all(int(radius))
	style.shadow_color = Color(0.0, 0.0, 0.0, 0.34)
	style.shadow_size = 16
	style.shadow_offset = Vector2(0.0, 6.0)
	draw_style_box(style, outer)

	# One quiet inner hairline; no double steel frames or hardware.
	var inner := outer.grow(-6.0)
	draw_polyline(_closed(_round_rect(inner, maxf(4.0, radius - 4.0))), Color(MechThemeScript.EDGE_LO, 0.85), 1.0, true)

	if divider_x > 0:
		var x := roundf(divider_x)
		var area := Rect2(12, 12, x - 12, size.y - 58)
		draw_rect(area, Color("#111e2ada"))
		draw_line(Vector2(x, 14), Vector2(x, area.end.y), Color("#534e43"), 1)
		for y in [20.0, area.end.y - 6]:
			draw_circle(Vector2(x, y), 3, MechThemeScript.GOLD, true, -1, true)
	# Match the corner accents of the tactical board.
	for corner: Vector2 in [Vector2.ZERO, Vector2.RIGHT, Vector2.DOWN, Vector2.ONE]:
		var toward := Vector2.ONE - corner * 2
		var p := corner * size + toward * 9
		var trim := PackedVector2Array([p + Vector2(0, toward.y * 34), p + Vector2(0, toward.y * 9),
				p + Vector2(toward.x * 9, 0), p + Vector2(toward.x * 34, 0)])
		draw_polyline(trim, Color("#c6a56d"), 2, true)
