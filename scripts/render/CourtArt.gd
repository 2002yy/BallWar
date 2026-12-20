extends RefCounted

# Runtime pieces for the royal court. Keep light fixed on the screen while
# the board turns to each seat and the guns traverse independently.
const INK := Color("#182837")
const SLATE := Color("#425a70")
const ASH := Color("#bac3c3")
const STONE := Color("#e6e2d6")
const SHADE := Color("#102134", 0.32)


static func _shadow(c: CanvasItem) -> Vector2:
	return Vector2(2, 4).rotated(-c.get_global_transform_with_canvas().get_rotation())


static func _plate(c: CanvasItem, p: Vector2, half: Vector2, cut: float, tint: Color) -> void:
	var x := half.x
	var y := half.y
	var path := PackedVector2Array([
		p + Vector2(-x + cut, -y), p + Vector2(x - cut, -y),
		p + Vector2(x, -y + cut), p + Vector2(x, y - cut),
		p + Vector2(x - cut, y), p + Vector2(-x + cut, y),
		p + Vector2(-x, y - cut), p + Vector2(-x, -y + cut)])
	c.draw_colored_polygon(path, tint)
	path.append(path[0])
	c.draw_polyline(path, tint, 1.0, true)


static func draw_gun(c: CanvasItem, s: Dictionary, r: float) -> void:
	var shadow := _shadow(c)
	var paint: Color = s.color
	var heat := maxf(s.burst_ratio, maxf(s.stockpile_ratio, s.salvo_kick))
	var recoil := maxf(s.muzzle_flash, s.salvo_kick)
	var face := paint.lerp(Color("#fff3d4"), 0.12 + heat * 0.65)
	if s.locked:
		face = face.lightened(0.26)
	# The plinth stays planted as the upper carriage turns.
	var angle := -c.get_global_transform_with_canvas().get_rotation()
	c.draw_circle(shadow, r * 1.05, SHADE, true, -1, true)
	c.draw_set_transform(Vector2.ZERO, angle)
	_plate(c, Vector2.ZERO, Vector2.ONE * r, r * 0.57, INK)
	_plate(c, Vector2.UP, Vector2.ONE * (r - 2), r * 0.51, ASH)
	_plate(c, Vector2.UP * 2, Vector2.ONE * (r - 3), r * 0.49, STONE)
	c.draw_circle(Vector2.ZERO, r * 0.76, INK, true, -1, true)
	c.draw_set_transform(Vector2.LEFT * recoil * recoil * 3.6)
	var tip := r * 1.8
	c.draw_line(shadow, shadow + Vector2(tip, 0), SHADE, 10, true)
	c.draw_line(Vector2.ZERO, Vector2(tip, 0), INK, 11, true)
	c.draw_line(Vector2.ZERO, Vector2(tip, 0), SLATE, 7, true)
	c.draw_line(Vector2(0, -2), Vector2(tip, -2), ASH, 1.7, true)
	c.draw_rect(Rect2(tip - 7, -6, 7, 12), INK)
	c.draw_rect(Rect2(tip - 6, -4, 4, 8), SLATE.lightened(0.23))
	c.draw_rect(Rect2(tip - 6, -4, 4, 2), ASH)
	_plate(c, Vector2(-2, 0), Vector2(14, 12), 6, INK)
	_plate(c, Vector2(-2, 0), Vector2(12, 10), 5, paint.darkened(0.45))
	_plate(c, Vector2(-2, 0) - shadow * 0.43, Vector2(11, 9), 5, face)
	c.draw_line(Vector2(-7, -5), Vector2(-7, 5), face.lightened(0.75), 2, true)
	c.draw_set_transform(Vector2.ZERO)


static func draw_wall(c: CanvasItem, rect: Rect2, hp: int, low: bool) -> void:
	var vertical := rect.size.y > rect.size.x
	var length := maxf(rect.size.x, rect.size.y)
	var width := minf(rect.size.x, rect.size.y)
	var shadow := _shadow(c)
	if not low:
		c.draw_rect(Rect2(rect.position + shadow, rect.size), SHADE)
	c.draw_set_transform(rect.get_center(), PI / 2 if vertical else 0.0)
	var bounds := Rect2(-length / 2, -width / 2, length, width)
	c.draw_rect(bounds.grow(0.6), INK, true, -1, true)
	if hp < 0:
		c.draw_rect(bounds, ASH)
		c.draw_rect(bounds.grow(-1.4), Color("#cecfcb"), true, -1, true)
		if not low:
			var blocks := roundi(length / width)
			for i in blocks:
				var x := (i + 0.5) * width - length / 2
				c.draw_rect(Rect2(x - 2.5, -3, 5, 5), STONE, true, -1, true)
	else:
		# Three clay-red leaves expose the remaining strength of a breach.
		c.draw_rect(bounds, Color("#593b37"))
		for i in 3:
			var x := (i - 1) * length / 3
			if i < hp:
				c.draw_rect(Rect2(x - length / 6 + 1, -3, length / 3 - 2, 6), Color("#bb6845"))
				c.draw_circle(Vector2(x, 0), 1.3, STONE, true, -1, true)
	c.draw_set_transform(Vector2.ZERO)


static func draw_towers(c: CanvasItem, cell: float) -> void:
	var shadow := _shadow(c)
	# Roof ridges sit on the four permanent corner blocks of the royal layout.
	for x in [28.5, 43.5]:
		for y in [28.5, 43.5]:
			var p := Vector2(x, y) * cell
			var half := Vector2.ONE * (cell + 1)
			_plate(c, p + shadow, half, 2, SHADE)
			_plate(c, p, half, 2, INK)
			_plate(c, p, half - Vector2.ONE, 2, STONE)
			var roof := Rect2(p - half, half * 2).grow(-2)
			var corners := [roof.position, Vector2(roof.end.x, roof.position.y),
				roof.end, Vector2(roof.position.x, roof.end.y)]
			for i in 4:
				var a: Vector2 = corners[i]
				var b: Vector2 = corners[(i + 1) % 4]
				var normal := ((a + b) * 0.5 - p).normalized()
				var light := 0.5 - 0.5 * normal.dot(shadow.normalized())
				c.draw_colored_polygon(PackedVector2Array([a, b, p - shadow * 0.55]),
					INK.lerp(Color("#758da0"), light))


# A non-solid gate. The lintel is above the scoring area, leaving all nine
# ownership cells visible. These screen-space details never receive input.
static func draw_gate(c: CanvasItem, path: PackedVector2Array, owner: int) -> void:
	var center := (path[0] + path[2]) * 0.5
	var tint := STONE if owner < 0 else GameConfig.faction_color(owner).lightened(0.25)
	c.draw_polyline(path, INK, 3, true)
	c.draw_polyline(path, tint, 1.25, true)
	for i in [1, 2]:
		var t: float = i / 3.0
		c.draw_line(path[0].lerp(path[1], t), path[3].lerp(path[2], t), SHADE, 1, true)
		c.draw_line(path[0].lerp(path[3], t), path[1].lerp(path[2], t), SHADE, 1, true)
	var top := center + Vector2(0, -path[0].distance_to(center) - 4)
	c.draw_rect(Rect2(top - Vector2(11, 4), Vector2(22, 5)), INK)
	c.draw_rect(Rect2(top - Vector2(10, 3), Vector2(20, 3)), tint)
	for side in [-1, 1]:
		var p := top + Vector2(side * 9, 0)
		c.draw_rect(Rect2(p - Vector2(4, 4), Vector2(8, 11)), INK)
		c.draw_rect(Rect2(p - Vector2(3, 2), Vector2(6, 8)), STONE)
		c.draw_rect(Rect2(p + Vector2(1, -2), Vector2(2, 8)), ASH)
		c.draw_colored_polygon(PackedVector2Array([p + Vector2(-6, -2), p + Vector2(0, -9),
			p + Vector2(6, -2)]), INK)
		c.draw_line(p + Vector2(-3, -3), p + Vector2(0, -7), SLATE.lightened(0.4), 1.5, true)
