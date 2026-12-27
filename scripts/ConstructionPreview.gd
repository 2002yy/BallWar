extends Node2D
class_name ConstructionPreview

# Debug-only construction placement preview. It draws the real turret footprint
# (radius, not just the anchor cell) and the validation reason. It never mutates
# territory or entity state.

var cell: Vector2i = Vector2i(-1, -1)
var cell_size: int = 13
var issue: String = ""


func show_cell(next_cell: Vector2i, next_issue: String) -> void:
	cell = next_cell
	issue = next_issue
	visible = true
	queue_redraw()


func _draw() -> void:
	if cell.x < 0 or cell.y < 0:
		return
	var origin := Vector2(cell) * float(cell_size)
	var square := Rect2(origin, Vector2.ONE * float(cell_size))
	var center := square.get_center()
	var color := Color(0.47, 1.0, 0.68) if issue.is_empty() else Color(1.0, 0.43, 0.44)
	draw_rect(square, Color(color, 0.32))
	draw_rect(square, color, false, 2.0)
	draw_arc(center, GameConfig.TURRET_RADIUS, 0.0, TAU, 32, color, 2.0, true)
	# Show the real body and the default sweep envelope, not only the anchor cell.
	draw_circle(center, GameConfig.TURRET_RADIUS, Color(color, 0.10))
	var map_size: float = 1.0
	var field := get_parent() as Battlefield
	if field != null:
		map_size = float(field.grid_size * field.cell_size)
	var map_center := Vector2.ONE * map_size * 0.5
	var aim := (map_center - center).angle()
	var muzzle := GameConfig.TURRET_RADIUS + 17.0
	for angle in [aim - deg_to_rad(50.0), aim + deg_to_rad(50.0)]:
		var tip := center + Vector2.RIGHT.rotated(angle) * muzzle
		draw_line(center, tip, Color(color, 0.55), 1.0)
	var text := "可建" if issue.is_empty() else issue
	var font := ThemeDB.fallback_font
	var font_size := 16
	var rotation_angle := get_global_transform_with_canvas().get_rotation()
	draw_set_transform(center, -rotation_angle)
	var text_width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var relative := (center - map_center).rotated(rotation_angle)
	var label_x := clampf(-text_width / 2.0, 5.0 - map_center.x - relative.x, map_center.x - relative.x - text_width - 5.0)
	var label_y := -24.0 if relative.y > 0 else 40.0
	draw_rect(Rect2(Vector2(label_x - 4.0, label_y - 14.0), Vector2(text_width + 8.0, 19.0)), Color(0.04, 0.07, 0.10, 0.95))
	draw_string(font, Vector2(label_x, label_y), text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, color)
