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


static func _plate(c: CanvasItem, p: Vector2, half: Vector2, cut: float, tint: Color, light := Vector2.ZERO) -> void:
	var x := half.x
	var y := half.y
	var path := PackedVector2Array([
		p + Vector2(-x + cut, -y), p + Vector2(x - cut, -y),
		p + Vector2(x, -y + cut), p + Vector2(x, y - cut),
		p + Vector2(x - cut, y), p + Vector2(-x + cut, y),
		p + Vector2(-x, y - cut), p + Vector2(-x, -y + cut)])
	if light != Vector2.ZERO:
		var colors := PackedColorArray()
		for point in path:
			var intensity := (point - p).normalized().dot(light)
			colors.append(tint.lightened(0.42 * intensity) if intensity > 0.0 else tint.darkened(-0.38 * intensity))
		c.draw_polygon(path, colors)
		return
	c.draw_colored_polygon(path, tint)
	path.append(path[0])
	c.draw_polyline(path, tint, 1.0, true)


static func draw_gun(c: CanvasItem, s: Dictionary, r: float) -> void:
	var shadow := _shadow(c)
	var paint: Color = s.color
	var heat := maxf(s.burst_ratio, maxf(s.stockpile_ratio, s.salvo_kick))
	var recoil := maxf(s.muzzle_flash, s.salvo_kick)
	var light := -shadow.normalized()
	var face := paint.lerp(Color("#fff3d4"), 0.06 + heat * 0.65)
	if s.locked:
		face = face.lightened(0.26)

	# The stone footing stays planted. The gun and its mantlet recoil together.
	var angle := -c.get_global_transform_with_canvas().get_rotation()
	c.draw_circle(shadow * 1.45, r * 1.12, Color(INK, 0.16), true, -1, true)
	c.draw_circle(shadow, r * 1.04, SHADE, true, -1, true)
	c.draw_set_transform(Vector2.ZERO, angle)
	_plate(c, Vector2.ZERO, Vector2.ONE * r, r * 0.56, INK)
	_plate(c, Vector2.UP, Vector2.ONE * (r - 1.5), r * 0.51, ASH, Vector2(-0.45, -0.89))
	_plate(c, Vector2.UP * 2, Vector2.ONE * (r - 3), r * 0.49, SLATE)
	c.draw_circle(Vector2.ZERO, r * 0.84, INK, true, -1, true)
	c.draw_arc(Vector2.ZERO, r * 0.89, PI, TAU * 0.9, 18, STONE, 1.7, true)
	c.draw_set_transform(Vector2.LEFT * recoil * recoil * 3.6)
	var tip := r * 1.8
	var end := Vector2(tip, 0)
	var shine := Vector2(0, light.y * 2.7)
	c.draw_line(shadow, shadow + end, SHADE, 10, true)
	c.draw_line(Vector2.ZERO, end, INK, 12, true)
	c.draw_line(Vector2.ZERO, end, SLATE, 9, true)
	c.draw_line(shine * 0.7, end + shine * 0.7, Color("#8496a3"), 4, true)
	c.draw_line(shine, end + shine, Color("#dae6e7"), 1.2, true)
	_plate(c, end - Vector2(4, 0), Vector2(4, 7.0), 1.5, INK)
	_plate(c, end - Vector2(4.5, 0), Vector2(2.5, 6), 1, SLATE.lightened(0.27), light)
	c.draw_line(end - Vector2(6, 5), end - Vector2(6, -5), face, 1.7, true)
	c.draw_line(end - Vector2(1, 3), end - Vector2(1, -3), Color("#0b141e"), 2, true)
	_plate(c, Vector2(13, 0), Vector2(4, 7), 2, INK)
	_plate(c, Vector2(13, 0), Vector2(3, 6), 2, SLATE, light)

	# Twin bevelled cheeks flank a recessed steel collar. Same silhouette
	# and insignia for every seat, including the local commander.
	var base := Vector2(-1, 0)
	var cap := base + light * 1.5
	_plate(c, base, Vector2(14, 13), 5, INK)
	_plate(c, base, Vector2(12.5, 12), 4, paint.darkened(0.36), light)
	_plate(c, cap, Vector2(12, 10.5), 4, face, light)
	for side in [-1, 1]:
		var cheek := cap + Vector2(4, side * 9)
		_plate(c, cheek, Vector2(10, 4.5), 2.8, INK)
		_plate(c, cheek + light * 0.65, Vector2(9, 3.3), 2.4, face, light)
		c.draw_line(cheek + Vector2(4, -2), cheek + Vector2(4, 2), Color(INK, 0.67), 1.8, true)
	var hatch := cap + Vector2(-3, 0)
	c.draw_circle(hatch, 9.4, INK, true, -1, true)
	c.draw_circle(hatch + light * 0.5, 8, paint.darkened(0.33), true, -1, true)
	c.draw_circle(hatch + light * 1.65, 6.8, face, true, -1, true)
	c.draw_arc(hatch + light, 6.8, light.angle() - 1.15, light.angle() + 1.15, 12, Color(STONE, 0.92), 1.85, true)
	c.draw_circle(hatch + light * 4.3, 2.4, Color(Color.WHITE, 0.72), true, -1, true)
	if recoil > 0.0:
		c.draw_circle(end, 5.5 * recoil, Color("#fff0ad", recoil), true, -1, true)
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
		var light := -shadow.rotated(-PI / 2 if vertical else 0.0).normalized()
		c.draw_rect(bounds, Color("#70828b"), true, -1, true)
		c.draw_rect(Rect2(bounds.position + light * 1.15, bounds.size).grow(-0.55), ASH, true, -1, true)
		if not low:
			var blocks := roundi(length / width)
			for i in blocks:
				var x := (i + 0.5) * width - length / 2
				_plate(c, Vector2(x, 0), Vector2(3.6, 3.4), 0.55, SLATE)
				_plate(c, Vector2(x, 0) + light * 1.4, Vector2(3.4, 3.0), 0.55, STONE, light * 0.57)
	else:
		# Three clay-red leaves expose the remaining strength of a breach.
		c.draw_rect(bounds, Color("#593b37"))
		for i in 3:
			var x := (i - 1) * length / 3
			if i < hp:
				_plate(c, Vector2(x, 0), Vector2(length / 6 - 0.95, 3.3), 0.9, Color("#bd623e"), Vector2(-0.5, -0.8))
				c.draw_circle(Vector2(x, 0), 1.55, STONE, true, -1, true)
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
			var ridge := p - shadow * 0.6
			_plate(c, ridge, half - Vector2.ONE, 1.4, INK)
			var roof := Rect2(ridge - half, half * 2).grow(-2)
			var corners := [roof.position, Vector2(roof.end.x, roof.position.y),
				roof.end, Vector2(roof.position.x, roof.end.y)]
			for i in 4:
				var a: Vector2 = corners[i]
				var b: Vector2 = corners[(i + 1) % 4]
				var normal := ((a + b) * 0.5 - ridge).normalized()
				var light := 0.5 - 0.5 * normal.dot(shadow.normalized())
				c.draw_colored_polygon(PackedVector2Array([a, b, ridge - shadow * 0.64]),
					INK.lerp(Color("#8ba3b3"), light))
			c.draw_circle(ridge - shadow * 0.64, 1.35, STONE, true, -1, true)


# A non-solid gate. The lintel is above the scoring area, leaving all nine
# ownership cells visible. These screen-space details never receive input.
static func draw_gate(c: CanvasItem, path: PackedVector2Array, owner: int, pulse: float) -> void:
	var center := (path[0] + path[2]) * 0.5
	var tint := STONE if owner < 0 else GameConfig.faction_color(owner).lightened(0.25)
	if pulse > 0.0:
		var wave := PackedVector2Array()
		for point in path:
			wave.append(center + (point - center) * (1.0 + (1.0 - pulse) * 0.93))
		c.draw_polyline(wave, Color(tint.lightened(0.42), pulse), 1.0 + pulse * 2.6, true)
	c.draw_polyline(path, INK, 3, true)
	c.draw_polyline(path, tint, 1.25, true)
	for i in [1, 2]:
		var t: float = i / 3.0
		c.draw_line(path[0].lerp(path[1], t), path[3].lerp(path[2], t), SHADE, 1, true)
		c.draw_line(path[0].lerp(path[3], t), path[1].lerp(path[2], t), SHADE, 1, true)
	var top := center + Vector2(0, -path[0].distance_to(center) - 4)
	# Slate arch, limestone piers, coloured lintel. Keep the opening clear.
	var arch := top + Vector2(0, 4)
	c.draw_arc(arch, 7, PI, TAU, 12, INK, 6.0, true)
	c.draw_arc(arch, 7, PI, TAU, 12, STONE, 3.0, true)
	_plate(c, top + Vector2.UP * 3, Vector2(11, 3), 1.0, INK)
	_plate(c, top + Vector2.UP * 3, Vector2(10, 2), 1.0, tint, Vector2(-0.4, -0.6))
	for side in [-1, 1]:
		var p := top + Vector2(side * 9, 0)
		_plate(c, p + Vector2.DOWN * 2, Vector2(4, 5), 1, INK)
		_plate(c, p + Vector2.DOWN * 2, Vector2(3, 4), 1, STONE, Vector2(-0.7, -0.4))
		c.draw_line(p, p + Vector2(0, 3), SLATE, 1.6, true)
		var roof := PackedVector2Array([p + Vector2(-6, -2), p + Vector2(0, -10), p + Vector2(6, -2)])
		c.draw_colored_polygon(roof, INK)
		c.draw_colored_polygon(PackedVector2Array([roof[0], roof[1], p + Vector2(-1, -3)]), Color("#73889c"))
