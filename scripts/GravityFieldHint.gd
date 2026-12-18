extends Node2D
class_name GravityFieldHint

# G5-E4-B2 basic field hint. Pure presentation: it reads the frozen field
# geometry and never changes the field, bullets, tick or RNG.

var field = null


var _time := 0.0
var _painted := false


func _process(delta: float) -> void:
	if get_tree().paused:
		return
	var live: bool = field != null and not field.ended and (field.active or field.announced)
	if live or _painted:
		_time += delta
		_painted = live
		queue_redraw()


func _draw() -> void:
	if field == null or field.ended:
		return
	if not (bool(field.announced) or bool(field.active) or bool(field.ended)):
		return
	var active: bool = bool(field.active)
	var announced: bool = bool(field.announced)
	var alpha: float = 0.0
	if active:
		alpha = 0.16
	elif announced:
		alpha = 0.07
	if alpha > 0.0:
		draw_circle(field.center, float(field.outer_radius), Color(0.42, 0.82, 0.95, alpha))
		draw_circle(field.center, float(field.core_radius), Color(0.80, 0.96, 1.0, alpha * 1.4))
	var ring_alpha: float = 0.55 if active else 0.28
	if active:
		for i in 12:
			var dir := Vector2.from_angle(TAU * i / 12)
			var k := fposmod(_time * 0.64 + 0.5 * (i % 2), 1.0)
			var p: Vector2 = field.center + dir * lerpf(field.outer_radius - 9, field.core_radius, k)
			var tail := p + dir * 7.0
			var side := dir.orthogonal() * 4.0
			draw_polyline(PackedVector2Array([tail + side, p, tail - side]), Color(0.84, 1, 1, sin(PI * k)), 2.4, true)
	draw_arc(field.center, float(field.outer_radius), 0.0, TAU, 96,
		Color(0.42, 0.82, 0.95, ring_alpha), 2.0, true)
	draw_arc(field.center, float(field.core_radius), 0.0, TAU, 64,
		Color(0.80, 0.96, 1.0, ring_alpha), 1.5, true)
