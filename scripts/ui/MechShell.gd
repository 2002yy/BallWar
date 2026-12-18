extends Control

# V07-2 clean menu shell: a quiet rounded card surface with one hairline inner
# border and a small warm top accent. The old chamfered steel plate, bolts,
# lamps, vents and hazard stripes were removed as visual noise. Presentation
# only: no gameplay state is read or written here.

const MechThemeScript = preload("res://scripts/ui/MechTheme.gd")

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

	# A short warm accent line at the upper-left inside edge gives the card a
	# point of focus without decorating the whole frame.
	var accent_y: float = outer.position.y + 15.0
	draw_line(
		Vector2(outer.position.x + 26.0, accent_y),
		Vector2(outer.position.x + minf(156.0, outer.size.x * 0.26), accent_y),
		Color(MechThemeScript.GOLD, 0.75), 2.0, true
	)
