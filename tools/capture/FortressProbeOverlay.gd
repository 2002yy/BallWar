extends Node2D

# Evidence-only overlay for the G2-C capture. Production has no wall visuals
# yet (that is the separate visual batch); this draws the collision rectangles
# so a real-window screenshot can show what the simulation is doing.
# It never reads or writes gameplay state.

var terrain = null
var battlefield = null


func _draw() -> void:
	if terrain == null or battlefield == null:
		return
	var font: Font = ThemeDB.fallback_font
	for wall_id in terrain.active_wall_ids():
		var local_rect: Rect2 = terrain.wall_rect(wall_id)
		if local_rect.size == Vector2.ZERO:
			continue
		var rect := Rect2(battlefield.to_global(local_rect.position), local_rect.size)
		var breakable: bool = bool(terrain.is_wall_breakable(wall_id))
		var fill: Color = Color(1.0, 0.62, 0.20, 0.30) if breakable else Color(0.35, 0.82, 1.0, 0.26)
		var edge: Color = Color(1.0, 0.78, 0.42) if breakable else Color(0.62, 0.90, 1.0)
		draw_rect(rect, fill, true)
		draw_rect(rect, edge, false, 2.0)
		var hp: int = int(terrain.wall_hp(wall_id))
		for pip in range(hp):
			draw_rect(Rect2(rect.position + Vector2(3.0 + float(pip) * 5.0, rect.size.y - 8.0), Vector2(4.0, 4.0)), Color.WHITE, true)
		draw_string(font, rect.position + Vector2(3.0, 12.0), "%s%s" % ["P" if not breakable else "B", str(wall_id)], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color.WHITE)
