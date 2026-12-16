extends Control
class_name MapPreview

# C5 setup preview. It is a schematic, not the in-match renderer: four faction
# quadrants, the chosen facility layout or wall layout, and a light grid. It
# never mutates the map or the rules.

var map_id: String = MapRules.CLASSIC_PLAINS
var grid_size: int = 40


func set_map(new_map_id: String, new_grid_size: int) -> void:
	map_id = new_map_id
	grid_size = maxi(10, new_grid_size)
	queue_redraw()


func _draw() -> void:
	var side: float = minf(size.x, size.y) - 8.0
	if side <= 0.0:
		return
	var origin: Vector2 = (size - Vector2(side, side)) * 0.5
	var cell: float = side / float(grid_size)
	draw_rect(Rect2(origin, Vector2(side, side)), Color(0.02, 0.05, 0.07), true)
	var preview_shape: String = MapRules.shape_id(map_id)
	if preview_shape != "":
		var fc: int = MapRules.faction_count(map_id)
		var partition: Dictionary = MapDefinition.partition_cells(preview_shape, grid_size, fc)
		if bool(partition.get("ok", false)):
			var p_owners: Array = partition.get("owners", [])
			var p_mask: Array = partition.get("mask", [])
			for px in range(grid_size):
				for py in range(grid_size):
					if not bool(p_mask[px][py]):
						continue
					var p_owner: int = int(p_owners[px][py])
					if p_owner < 0:
						continue
					draw_rect(Rect2(origin + Vector2(float(px), float(py)) * cell, Vector2(cell + 0.5, cell + 0.5)),
						GameConfig.faction_color(p_owner).darkened(0.35), true)
		var center: Vector2 = origin + Vector2(side * 0.5, side * 0.5)
		var half: float = side * 0.5
		var poly := PackedVector2Array()
		for v in MapDefinition.polygon_vertices(preview_shape):
			poly.append(center + (v as Vector2) * half)
		if poly.size() >= 3:
			poly.append(poly[0])
			draw_polyline(poly, Color(0.46, 0.78, 0.96, 0.85), 2.0, true)
		var spawn_points: Array = MapDefinition.edge_midpoints_local(preview_shape, side, 0.08)
		for sp_idx in range(spawn_points.size()):
			var sp: Vector2 = origin + (spawn_points[sp_idx] as Vector2)
			draw_circle(sp, 3.0, GameConfig.faction_color(sp_idx).lightened(0.35))
		return
	var half: int = grid_size / 2
	for qx in range(2):
		for qy in range(2):
			var faction: int = qx + qy * 2
			var rect := Rect2(
				origin + Vector2(float(qx * half) * cell, float(qy * half) * cell),
				Vector2(float(half) * cell, float(half) * cell)
			)
			draw_rect(rect, GameConfig.faction_color(faction).darkened(0.35), true)
	for index in range(1, grid_size):
		if index % 5 != 0:
			continue
		var x: float = origin.x + float(index) * cell
		var y: float = origin.y + float(index) * cell
		draw_line(Vector2(x, origin.y), Vector2(x, origin.y + side), Color(1, 1, 1, 0.08), 1.0)
		draw_line(Vector2(origin.x, y), Vector2(origin.x + side, y), Color(1, 1, 1, 0.08), 1.0)
	var layout: String = MapRules.facility_layout(map_id)
	if not layout.is_empty():
		for point in MapRules.facility_points_for_layout(grid_size, layout.to_lower()):
			var center: Vector2 = origin + point * cell
			draw_circle(center, maxf(3.0, cell * 0.9), Color(0.62, 0.70, 0.78))
	var fortress_layout: String = MapRules.fortress_layout(map_id)
	if not fortress_layout.is_empty():
		for spec in FortressLayouts.specs(fortress_layout, grid_size):
			var spec_origin: Vector2i = spec["origin"]
			var spec_size: Vector2i = spec["size"]
			draw_rect(
				Rect2(origin + Vector2(spec_origin) * cell, Vector2(spec_size) * cell),
				Color(0.58, 0.63, 0.68, 0.9),
				true
			)
	draw_rect(Rect2(origin, Vector2(side, side)), Color(0.46, 0.78, 0.96, 0.55), false, 1.0)
