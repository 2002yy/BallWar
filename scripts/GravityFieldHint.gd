extends Node2D
class_name GravityFieldHint

# G5-E4-B2 basic field hint. Pure presentation: it reads the frozen field
# geometry and never changes the field, bullets, tick or RNG.

var field = null


func _process(_delta: float) -> void:
	if field != null:
		queue_redraw()


func _draw() -> void:
	if field == null:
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
	if bool(field.ended):
		ring_alpha = 0.12
	draw_arc(field.center, float(field.outer_radius), 0.0, TAU, 96,
		Color(0.42, 0.82, 0.95, ring_alpha), 2.0, true)
	draw_arc(field.center, float(field.core_radius), 0.0, TAU, 64,
		Color(0.80, 0.96, 1.0, ring_alpha), 1.5, true)
