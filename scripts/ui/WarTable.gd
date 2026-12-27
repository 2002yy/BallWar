extends "res://scripts/MapPreview.gd"

# Only the home screen animates. MapPreview remains the authority for territory
# geometry, spawn locations and hit testing. No match state or random stream.
const Renderer = preload("res://scripts/render/TurretRenderer.gd")
const GOLD := Color("#ffdc90")
const INK := Color("#101b25")
const PERIOD := 4.8
const FLIGHT := 0.88
const STEP := 1.0 / 30.0

var _lighting := ShaderMaterial.new()
var guns: Array[Node2D] = []
var effects := Node2D.new()
var clock := 0.38
var _elapsed := 0.0
var _radius := 15.0
var _low := false
var _active := false


func _ready() -> void:
	_lighting.shader = preload("res://scripts/ui/MapLight.gdshader")
	for i in 8:
		var gun := Node2D.new()
		add_child(gun)
		gun.draw.connect(_draw_gun.bind(i))
		guns.append(gun)
	add_child(effects)
	effects.draw.connect(_draw_fire)
	visibility_changed.connect(_sync_motion)
	_sync_motion()


func set_quality(low: bool) -> void:
	_low = low
	_sync_motion()


func _sync_motion() -> void:
	_active = not _low and not ArtStyle.low_effect() and is_visible_in_tree()
	material = _lighting if _active else null
	set_process(_active)
	queue_redraw()


func _process(delta: float) -> void:
	_elapsed += delta
	if _elapsed < STEP:
		return
	var rest := fmod(_elapsed, STEP)
	clock = fposmod(clock + _elapsed - rest, PERIOD)
	_elapsed = rest
	for i in guns.size():
		if not guns[i].visible:
			continue
		var age := _age(i)
		# Settle onto a firing line before the muzzle flashes.
		guns[i].rotation = guns[i].position.direction_to(size * 0.5).angle() + _aim(i, age)
		if age < 0.25 or delta > 0.08:
			guns[i].queue_redraw()
	effects.queue_redraw()


func _age(id: int) -> float:
	# A fixed cadence with separated neighbours, independent of selection.
	var count := MapRules.faction_count(map_id)
	return fposmod(clock - float((count - id) % count) * PERIOD / count, PERIOD)


func _aim(i: int, age: float) -> float:
	var sweep := sin(maxf(0.0, age - FLIGHT) * TAU / (PERIOD - FLIGHT)) * 0.17
	return (0.11 + sweep) * (1.0 if i % 2 == 0 else -1.0)


func _draw_gun(i: int) -> void:
	var flash := maxf(0.0, 1.0 - _age(i) / 0.15) if _active else 0.0
	Renderer.draw(guns[i], {"color": preview_color(i), "radius": _radius,
		"health_ratio": 1.0, "upgrade_level": 0, "muzzle_flash": flash})


func _seat_color(i: int) -> Color:
	var color := preview_color(i)
	return color.lerp(Color("#e0e1d2"), 0.13) if i == seat else color.lerp(Color("#202d3c"), 0.36)


func _draw_seats() -> void:
	var span := minf(size.x, size.y) - 8.0
	var points := positions()
	_radius = clampf(span * 0.039, 8.0, 20.0)
	_lighting.set_shader_parameter("extent", size)
	draw_set_transform_matrix(_view_transform(_map_positions()))
	_draw_frontiers(span)
	draw_set_transform_matrix(Transform2D.IDENTITY)
	_draw_rim(span)
	for i in guns.size():
		var gun := guns[i]
		gun.visible = i < points.size()
		if not gun.visible:
			continue
		gun.position = points[i]
		gun.rotation = points[i].direction_to(size * 0.5).angle() + _aim(i, _age(i))
		gun.queue_redraw()
		if i == seat or i == hover:
			var edge := GOLD if i == seat else Color.WHITE
			draw_arc(points[i], _radius + 3, 0, TAU, 48, INK, 5, true)
			draw_arc(points[i], _radius + 3, 0, TAU, 48, edge, 2, true)
	effects.queue_redraw()


func _draw_frontiers(span: float) -> void:
	if p_owners.is_empty():
		return
	var origin := (size - Vector2.ONE * span) * 0.5
	var step := span / grid_size
	var lines := PackedVector2Array()
	for x in grid_size:
		for y in grid_size:
			var here: int = p_owners[x][y]
			if here < 0 or here == seat:
				continue
			var pos := origin + Vector2(x, y) * step
			if x > 0 and p_owners[x - 1][y] not in [here, seat, -1]:
				lines.append(pos)
				lines.append(pos + Vector2.DOWN * step)
			if y > 0 and p_owners[x][y - 1] not in [here, seat, -1]:
				lines.append(pos)
				lines.append(pos + Vector2.RIGHT * step)
	if not lines.is_empty():
		draw_multiline(lines, Color("#08121e65"), 2.4)
		draw_multiline(lines, Color("#faefdb50"), 1.0)


func _draw_rim(span: float) -> void:
	var rect := Rect2((size - Vector2.ONE * span) * 0.5, Vector2.ONE * span)
	# Recess the board into the table. Brass registration marks follow its bounds.
	draw_rect(rect.grow(2), INK, false, 5)
	draw_rect(rect.grow(3), Color("#84929c"), false, 1)
	for corner: Vector2 in [Vector2.ZERO, Vector2.RIGHT, Vector2.DOWN, Vector2.ONE]:
		var base := rect.position + corner * span
		var toward := Vector2.ONE - corner * 2
		for axis: Vector2 in [Vector2.RIGHT, Vector2.DOWN]:
			var start := base - toward * 3
			draw_line(start, start + axis * toward * 25, GOLD, 3, true)
		if not p_mask.is_empty() and span > 280:
			var screw := base + toward * 11
			draw_circle(screw, 4, INK, true, -1, true)
			draw_line(screw - Vector2(2, 1), screw + Vector2(2, 1), Color("#ae9b76"), 1.5, true)


func _draw_fire() -> void:
	if seat < 0 or not guns[seat].visible:
		return
	var mine := guns[seat].position
	var inward := mine.direction_to(size * 0.5)
	var reach := mine.distance_to(size * 0.5)
	if _active and reach > 82:
		for i in guns.size():
			if guns[i].visible and _age(i) < FLIGHT + 0.31:
				_draw_shot(guns[i], preview_color(i), _age(i))
		for k in 3:
			var angle := k * TAU / 3 + clock * TAU / PERIOD
			effects.draw_arc(mine, _radius + 7, angle, angle + 1.18, 14, GOLD, 2, true)
	if reach < 84:
		return
	# Keep the badge off the firing line and the cannon, including at corners.
	var tangent := inward.orthogonal()
	var pos := mine + inward * (_radius + 27) + tangent * minf(43, reach * 0.29)
	var pad := Vector2(26, 15)
	pos = pos.clamp(pad, size - pad).round()
	var box := Rect2(pos - Vector2(23, 13), Vector2(46, 26))
	effects.draw_rect(box, INK)
	effects.draw_rect(box, GOLD, false, 1.5)
	effects.draw_string(get_theme_default_font(), pos + Vector2(-23, 6), "我方",
		HORIZONTAL_ALIGNMENT_CENTER, 46, 16, GOLD)


func _draw_shot(gun: Node2D, color: Color, age: float) -> void:
	var dir := Vector2.from_angle(gun.rotation)
	var start := gun.position + dir * _radius * 1.78
	var end := gun.position + dir * gun.position.distance_to(size * 0.5) * 0.87
	if age < FLIGHT:
		var p := start.lerp(end, age / FLIGHT)
		var tail := start.lerp(end, maxf(0.0, age / FLIGHT - 0.22))
		effects.draw_line(tail, p, Color(color.lightened(0.35), 0.44), 5, true)
		effects.draw_line(tail, p, Color("#ffedbe"), 1.5, true)
		effects.draw_circle(p, 5, INK, true, -1, true)
		effects.draw_circle(p, 3.7, color.lightened(0.45), true, -1, true)
		effects.draw_circle(p - Vector2.ONE, 1.7, Color.WHITE, true, -1, true)
	else:
		var t := clampf((age - FLIGHT) / 0.31, 0, 1)
		effects.draw_arc(end, 3 + 15 * t, 0, TAU, 24, Color(GOLD, 1 - t), 1.6, true)
		for i in 6:
			var ray := Vector2.from_angle(i * TAU / 6 + gun.rotation)
			effects.draw_line(end + ray * 12 * t, end + ray * (7 + 9 * t), Color("#fffbdd", 1 - t), 2, true)
