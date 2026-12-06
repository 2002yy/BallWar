extends Node2D

# G3-A presentation-only collision flash. No simulation state, no RNG.

const LIFETIME: float = 0.22

var _life: float = LIFETIME
var _color: Color = Color(1.0, 0.94, 0.62)


func setup(world_position: Vector2, first_faction: int, second_faction: int) -> void:
	global_position = world_position
	var first: Color = GameConfig.faction_color(first_faction)
	var second: Color = GameConfig.faction_color(second_faction)
	_color = first.lerp(second, 0.5).lightened(0.55)


func _process(delta: float) -> void:
	_life -= delta
	if _life <= 0.0:
		queue_free()
		return
	queue_redraw()


func _draw() -> void:
	var ratio: float = clampf(_life / LIFETIME, 0.0, 1.0)
	var radius: float = 4.0 + 18.0 * ratio
	draw_circle(Vector2.ZERO, radius, Color(_color.r, _color.g, _color.b, ratio * 0.7))
	draw_circle(Vector2.ZERO, radius * 0.55, Color(1.0, 1.0, 1.0, ratio))
	for index in range(4):
		var angle: float = TAU * float(index) / 4.0 + 0.3
		var start: Vector2 = Vector2.RIGHT.rotated(angle) * radius * 0.7
		var end: Vector2 = Vector2.RIGHT.rotated(angle) * radius * 1.7
		draw_line(start, end, _color, 2.0)
