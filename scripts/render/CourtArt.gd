extends RefCounted

# Runtime pieces for the royal court. Keep light fixed on the screen while
# the board turns to each seat and the guns traverse independently.
const SPIRES = preload("res://assets/ui/court_spires.png")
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


static func draw_wall(c: CanvasItem, rect: Rect2, hp: int, low: bool, heat := 0.0) -> void:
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
		c.draw_rect(bounds, Color("#442c2d"))
		if not low:
			for edge in [-1, 1]:
				var y := width * 0.42 * float(edge)
				c.draw_line(Vector2(-length * 0.5, y), Vector2(length * 0.5, y), Color("#bc7955"), 1.15, true)
		for i in 3:
			var x := (i - 1) * length / 3
			if i < hp:
				_plate(c, Vector2(x, 0), Vector2(length / 6 - 0.95, 3.3), 0.9, Color("#d66232"), Vector2(-0.5, -0.8))
				c.draw_circle(Vector2(x, 0), 1.65, Color("#ffedb7"), true, -1, true)
			elif not low:
				var hot := heat if i == hp else 0.0
				var split := PackedVector2Array([Vector2(x - 2, -3.6), Vector2(x + 1, -0.9),
					Vector2(x - 1, 0.8), Vector2(x + 2, 3.6)])
				if hot > 0:
					c.draw_circle(Vector2(x, 0), width * 0.7, Color("#ff7131", 0.72 * hot), true, -1, true)
				c.draw_polyline(split, INK, 3.3, true)
				c.draw_polyline(split, Color("#aa6041").lerp(Color("#fff4c0"), hot), 1.55, true)
	c.draw_set_transform(Vector2.ZERO)


const CORNERS := [Vector2(28.5, 28.5), Vector2(28.5, 43.5), Vector2(43.5, 28.5), Vector2(43.5, 43.5)]


static func tower_bounds(anchor: Vector2, cell: float) -> Rect2:
	var size := cell * 3.18
	return Rect2(anchor - Vector2(0.5, 0.66) * size, Vector2.ONE * size)


static func draw_towers(c: CanvasItem, cell: float) -> void:
	# Local anchors follow the four permanent corner blocks. The upright
	# silhouette and cast shadow stay consistent for every seat rotation.
	var rotation := -c.get_global_transform_with_canvas().get_rotation()
	for corner in CORNERS:
		c.draw_set_transform(corner * cell, rotation)
		c.draw_circle(Vector2(2, 4), cell * 1.36, SHADE, true, -1, true)
		c.draw_texture_rect_region(SPIRES, tower_bounds(Vector2.ZERO, cell), Rect2(0, 0, 192, 192))
	c.draw_set_transform(Vector2.ZERO)


# Two seats look straight down the castle wall. Keep the live label clear
# of a corner tower without moving the gate or its clickable roof.
static func clear_towers(label: Rect2, xf: Transform2D, cell: float) -> Vector2:
	for corner in CORNERS:
		var tower := tower_bounds(xf * (corner * cell), cell * xf.x.length())
		if label.intersects(tower):
			if label.get_center().x > tower.get_center().x:
				label.position.x = ceilf(tower.end.x)
			else:
				label.position.x = floorf(tower.position.x - label.size.x)
	return label.position


# The roof and the marker share a baseline above the furthest scoring corner.
static func gate_width(side: float) -> float:
	return clampf(side * 1.39, 36.0, 58.0)


static func gate_label_offset(side: float) -> float:
	return side / sqrt(2.0) + gate_width(side) * 0.69


static func gate_sprite(center: Vector2, side: float) -> Rect2:
	var width := gate_width(side)
	var foot := center + Vector2.UP * side / sqrt(2.0)
	return Rect2(foot - Vector2(0.5, 0.84) * width, Vector2.ONE * width)


# Keep the arch above the capture grid. Only the two visible towers and
# lintel are a shortcut, the nine cells below use normal field targeting.
static func draw_gate(c: CanvasItem, path: PackedVector2Array, owner: int, pulse: float, hover: bool) -> void:
	var center := (path[0] + path[2]) * 0.5
	var tint := STONE if owner < 0 else GameConfig.faction_color(owner).lightened(0.25)
	if pulse > 0.0:
		var wave := PackedVector2Array()
		for point in path:
			wave.append(center + (point - center) * (1.0 + (1.0 - pulse) * 0.93))
		c.draw_polyline(wave, Color(tint.lightened(0.42), pulse), 1.0 + pulse * 2.6, true)
	if hover:
		c.draw_polyline(path, Color("#baffef", 0.6), 6, true)
	c.draw_polyline(path, INK, 3, true)
	c.draw_polyline(path, tint, 1.25, true)
	for i in [1, 2]:
		var t: float = i / 3.0
		c.draw_line(path[0].lerp(path[1], t), path[3].lerp(path[2], t), SHADE, 1, true)
		c.draw_line(path[0].lerp(path[3], t), path[1].lerp(path[2], t), SHADE, 1, true)
	var sprite := gate_sprite(center, path[0].distance_to(path[1]))
	c.draw_texture_rect_region(SPIRES, sprite, Rect2(192, 0, 192, 192))
	# An occupied gate carries the public faction colour on the lintel.
	if owner >= 0:
		var shield := PackedVector2Array()
		for v in [Vector2(82, 67), Vector2(110, 67), Vector2(110, 98), Vector2(96, 110), Vector2(82, 98)]:
			shield.append(sprite.position + v * (sprite.size.x / 192.0))
		c.draw_colored_polygon(shield, GameConfig.faction_color(owner))
