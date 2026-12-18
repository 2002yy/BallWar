extends Node2D
class_name PreviewChassis

# V07-2 menu preview tabletop: one calm rounded table mat, a soft board well
# and quiet rounded backplates behind the four chamber devices. No metal frame,
# vents, bolts, instrument bands or chutes. Geometry matches PreviewScene.tscn
# and PreviewSceneView still injects faction ids for live palette switching.
# Presentation only: no simulation state is read or written.

const ArtStyle = preload("res://scripts/render/ArtStyle.gd")

@export var corner_faction_ids: Array = []

@export var machine_size: Vector2 = Vector2(672.0, 540.0)
@export var corner_cut: float = 26.0
@export var board_recess_half: float = 182.0
@export var chamber_inner_x: float = 202.0
@export var chamber_outer_x: float = 286.0
@export var chamber_top_y: float = -210.0
@export var chamber_bottom_y: float = 210.0
@export var chamber_height: float = 190.0


func _round_rect_points(r: Rect2, radius: float) -> PackedVector2Array:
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


func _rrect(r: Rect2, radius: float, fill: Color, border: Color = Color(0, 0, 0, 0), border_w: float = 0.0) -> void:
	var pts: PackedVector2Array = _round_rect_points(r, radius)
	draw_colored_polygon(pts, fill)
	if border_w > 0.0:
		var closed: PackedVector2Array = pts.duplicate()
		closed.append(pts[0])
		draw_polyline(closed, border, border_w, true)


func _draw() -> void:
	if machine_size.x < 40.0 or machine_size.y < 40.0:
		return
	var mat_rect := Rect2(-machine_size * 0.5 - Vector2(18.0, 18.0), machine_size + Vector2(36.0, 36.0))
	_rrect(Rect2(mat_rect.position + Vector2(0.0, 7.0), mat_rect.size), 26.0, Color(0.0, 0.0, 0.0, 0.24))
	_rrect(mat_rect, 26.0, ArtStyle.TABLE_MAT, ArtStyle.TABLE_EDGE, 1.4)

	# Board well around the live PreviewBoard (board 340x340 at ±170).
	var well_half: float = board_recess_half + 8.0
	var well := Rect2(Vector2(-well_half, -well_half), Vector2(well_half, well_half) * 2.0)
	_rrect(Rect2(well.position + Vector2(0.0, 5.0), well.size), 16.0, Color(0.0, 0.0, 0.0, 0.30))
	_rrect(well, 16.0, ArtStyle.BOARD_BASE, ArtStyle.BOARD_EDGE, 1.8)

	# Quiet trays behind the four chamber cabinets.
	for side in [-1.0, 1.0]:
		for anchor in [chamber_top_y, chamber_bottom_y]:
			var y0: float = anchor if anchor < 0.0 else anchor - chamber_height
			var x0: float = side * chamber_outer_x if side < 0.0 else side * chamber_inner_x
			var tray := Rect2(Vector2(x0 - 10.0, y0 - 10.0), Vector2(absf(chamber_outer_x - chamber_inner_x) + 20.0, chamber_height + 20.0))
			_rrect(tray, 16.0, Color(0.10, 0.14, 0.18, 0.78), Color(0.20, 0.26, 0.33, 0.85), 1.0)
