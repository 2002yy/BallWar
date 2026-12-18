extends Node2D
class_name PreviewChamber

# V07-2 menu preview chamber: the same painted miniature pinball cabinet used
# in battle, simplified for the small preview scale. Faction colour is resolved
# live from GameConfig.faction_color(faction_id) so palette changes redraw.
# Presentation only: no gameplay state is read or written.

const ArtStyle = preload("res://scripts/render/ArtStyle.gd")
const ChamberRenderer = preload("res://scripts/ChamberRenderer.gd")

@export var left_mode: bool = true
@export var chamber_size: Vector2 = Vector2(84.0, 190.0)
@export var faction_id: int = 0
@export var ball_count: int = 4

const BALL_SPOTS := [
	Vector2(0.32, 0.20),
	Vector2(0.68, 0.36),
	Vector2(0.30, 0.58),
	Vector2(0.66, 0.76),
]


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
	if chamber_size.x <= 6.0 or chamber_size.y <= 20.0:
		return
	var w: float = chamber_size.x
	var h: float = chamber_size.y
	var color: Color = GameConfig.faction_color(faction_id)
	var casing: Color = ArtStyle.cabinet_color(color)
	var outer := Rect2(Vector2.ZERO, chamber_size)

	_rrect(Rect2(outer.position + Vector2(1.6, 2.4), outer.size), 10.0, Color(0.0, 0.0, 0.0, 0.24))
	_rrect(outer, 10.0, casing, Color("#1A232C"), 1.4)

	# Dark header capsule.
	_rrect(Rect2(5.0, 5.0, w - 10.0, 16.0), 5.0, Color(0.095, 0.130, 0.165, 0.94), Color(0.30, 0.38, 0.46, 0.55), 1.0)
	draw_rect(Rect2(7.0, 8.0, 2.6, 10.0), Color(color.lightened(0.15), 0.95), true)
	draw_circle(Vector2(w - 13.0, 13.0), 2.6, Color("#E8D8B4"))

	# Dark glass playfield with light pegs.
	var glass := Rect2(5.5, 24.0, w - 11.0, h - 24.0 - 36.0)
	_rrect(glass, 7.0, Color("#1B2632").lerp(color, 0.08), Color(0.07, 0.10, 0.13, 0.92), 1.2)
	var peg_body: Color = Color("#DCD8CE")
	var peg_face: Color = Color("#F1ECE2")
	for row in range(4):
		var cols: int = 3 if row % 2 == 0 else 2
		for col in range(cols):
			var px: float = glass.position.x + glass.size.x * (float(col + 1) / float(cols + 1))
			var py: float = glass.position.y + 14.0 + float(row) * maxf(12.0, (glass.size.y - 34.0) / 3.0)
			var p := Vector2(px, py)
			draw_circle(p + Vector2(0.0, 0.8), 4.0, Color(0.0, 0.0, 0.0, 0.38))
			draw_circle(p, 3.2, Color("#18212A"))
			draw_circle(p, 2.2, peg_body)
			draw_circle(p + Vector2(-0.6, -0.7), 1.1, peg_face)

	# Live faction beads.
	var fcolor: Color = ArtStyle.bullet_color(color)
	var n: int = clampi(ball_count, 0, BALL_SPOTS.size())
	var br: float = maxf(2.6, glass.size.x * 0.062)
	for i in range(n):
		var spot: Vector2 = BALL_SPOTS[i]
		var bp := Vector2(glass.position.x + glass.size.x * spot.x, glass.position.y + glass.size.y * spot.y)
		draw_circle(bp + Vector2(0.8, 1.0), br + 1.0, Color(0.0, 0.0, 0.0, 0.25))
		draw_circle(bp, br + 0.8, Color("#18222B"))
		draw_circle(bp, br, fcolor)
		draw_circle(bp + Vector2(-br * 0.32, -br * 0.34), br * 0.34, Color(1, 1, 1, 0.86))

	# Gate tray with two clear direction plates.
	var tray_h: float = 28.0
	var tray := Rect2(5.5, h - tray_h - 5.0, w - 11.0, tray_h)
	_rrect(tray, 7.0, Color("#121B24"), Color(0.05, 0.07, 0.09, 0.92), 1.2)
	var left_col := Color("#63A8A1") if left_mode else Color("#D7B66F")
	var right_col := Color("#DE8B5F")
	var gap: float = 3.0
	var plate_w: float = (tray.size.x - 6.0 - gap) * 0.5
	var pl := Rect2(tray.position.x + 3.0, tray.position.y + 3.0, plate_w, tray.size.y - 6.0)
	var pr := Rect2(pl.end.x + gap, pl.position.y, plate_w, tray.size.y - 6.0)
	_rrect(pl, 4.0, left_col, Color(0.07, 0.10, 0.13, 0.82), 1.0)
	_rrect(pr, 4.0, right_col, Color(0.07, 0.10, 0.13, 0.82), 1.0)
	# A small bright seam where the two plates meet.
	draw_rect(Rect2(pl.end.x + gap * 0.5 - 1.0, pl.position.y, 2.0, pl.size.y), Color(1.0, 0.95, 0.84, 0.72), true)
